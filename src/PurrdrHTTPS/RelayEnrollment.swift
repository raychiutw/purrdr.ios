import Crypto
import Foundation
import PurrdrCore

// 啟用中繼模式(#979):在一台已經連得上的主機上(HTTPS 或 SSH 橋接,有寫入權限的裝置)
// 產生中繼配對金鑰、向後台註冊雜湊、請主機服務安裝配對,並記下主機的 Noise 公鑰(身分釘選)。
// 流程比照推播配對(purrdr.server#ADR-0019):金鑰只在 app 產生一次、交給主機,app 之後只留雜湊。

/// 交給主機服務的後台網址(依 app 環境:production／stage;由組合根提供,不存在主機設定裡)。
/// 中繼服務的網址只由後台隨憑證下發,不交給主機服務(purrdr.host#293)。
public struct RelayEndpoints: Sendable, Equatable {
    /// 後台 `POST /v1/relay/host-ticket` 的完整網址(https);主機服務拿配對金鑰來領憑證。
    public var hostTicket: URL

    public init(hostTicket: URL) {
        self.hostTicket = hostTicket
    }
}

/// 主機這一端(經現有連線):安裝配對、讀主機的 Noise 公鑰。
public protocol RelayHostInstalling: Sendable {
    /// 主機的 Noise 靜態公鑰(32 bytes)。取自 `welcome.host_identity`,簽章已由主機身分釘選驗過。
    /// 主機沒出示(舊版主機服務,或沒啟用中繼模式)丟 `RelayEnrollmentError.hostLacksRelay`。
    func hostNoisePublicKey() async throws -> Data
    /// 目前主機上已有的中繼配對金鑰雜湊;沒有是 `nil`。
    func installedKeyHash() async throws -> String?
    func install(key: String, endpoints: RelayEndpoints) async throws
}

/// 後台這一端:註冊與撤銷中繼配對(只送雜湊)。
public protocol RelayPairingRegistering: Sendable {
    func register(keyHash: String, name: String?) async throws
    func revoke(keyHash: String) async throws
}

public enum RelayEnrollmentError: Error, Equatable, Sendable {
    /// 這台主機的主機服務不支援中繼模式(太舊或沒啟用)。
    case hostLacksRelay
}

public struct RelayEnrollment: Sendable {
    private let host: any RelayHostInstalling
    private let backend: any RelayPairingRegistering
    private let randomKey: @Sendable () -> Data
    private let diagnostics: RelayDiagnosticsContext?

    /// - Parameter randomKey: 32 bytes 的亂數;只給測試固定。
    /// - Parameter diagnostics: 啟用各階段(主機公鑰、註冊、安裝、撤銷)的診斷(#1211);沒給就不記。
    public init(
        host: any RelayHostInstalling, backend: any RelayPairingRegistering,
        randomKey: @escaping @Sendable () -> Data = { Data(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) },
        diagnostics: RelayDiagnosticsContext? = nil
    ) {
        self.diagnostics = diagnostics
        self.host = host
        self.backend = backend
        self.randomKey = randomKey
    }

    /// 啟用:成功回要存進主機設定的 `RelayAddress`。任何一步失敗都不留下半套設定(後台已註冊的雜湊會撤銷)。
    public func enroll(name: String?, endpoints: RelayEndpoints) async throws -> RelayAddress {
        try await enroll(name: name, endpointsForKeyHash: { _ in endpoints })
    }

    /// 啟用,中繼服務網址要等雜湊註冊之後才拿得到(後台隨憑證下發,app 不內建網址):
    /// 註冊後呼叫 `endpointsForKeyHash`;它失敗(例如後台還沒開通網址)同樣撤銷剛註冊的雜湊、不留半套設定。
    public func enroll(
        name: String?, endpointsForKeyHash: @Sendable (_ keyHash: String) async throws -> RelayEndpoints
    ) async throws -> RelayAddress {
        let host = self.host
        let backend = self.backend
        let noisePublicKey = try await step("host_key") { try await host.hostNoisePublicKey() }
        let previousHash = try? await step("previous_hash") { try await host.installedKeyHash() }
        let key = randomKey()
        let keyHash = Self.hex(Data(SHA256.hash(data: key)))
        guard let address = RelayAddress(keyHash: keyHash, hostPublicKey: Self.hex(noisePublicKey)) else {
            throw RelayEnrollmentError.hostLacksRelay
        }
        try await step("register") { try await backend.register(keyHash: keyHash, name: name) }
        do {
            let endpoints = try await step("endpoints") { try await endpointsForKeyHash(keyHash) }
            try await step("install") { try await host.install(key: Self.hex(key), endpoints: endpoints) }
        } catch {
            // 主機沒裝上:後台那筆沒有用處,撤銷掉(撤銷失敗也不蓋掉原本的錯誤)。
            await revokeBestEffort(keyHash, purpose: "enroll_cleanup")
            throw error
        }
        // 換掉舊的配對:舊雜湊在後台撤銷(主機已改用新金鑰)。
        if let previousHash, previousHash != keyHash { await revokeBestEffort(previousHash, purpose: "replace_previous") }
        return address
    }

    /// 刪除中繼主機時:後台撤銷雜湊(金鑰從此領不到憑證);撤銷失敗不擋刪除。
    /// - Parameter purpose: 診斷用的固定代碼(`discard`、`delete_host`…),說明為什麼撤銷。
    public func revoke(_ address: RelayAddress, purpose: String = "discard") async {
        await revokeBestEffort(address.keyHash, purpose: purpose)
    }

    /// 盡力撤銷:在獨立的 Task 裡送,所以呼叫端已被取消時請求也不會一開始就失敗(否則後台會留下孤兒雜湊)。
    /// 撤銷本身失敗不往外丟。
    private func revokeBestEffort(_ keyHash: String, purpose: String) async {
        let backend = backend
        let diagnostics = diagnostics
        await Task.detached {
            let start = diagnostics?.now
            do {
                try await backend.revoke(keyHash: keyHash)
                diagnostics?.emit(RelayDiagnosticEvent(
                    "revoke_ok", reason: purpose, value: start.flatMap { diagnostics?.milliseconds(since: $0) }))
            } catch {
                diagnostics?.emit(RelayDiagnosticEvent(
                    "revoke_failed", reason: RelayDiagnosticsContext.reason(of: error), stage: purpose,
                    value: start.flatMap { diagnostics?.milliseconds(since: $0) },
                    fields: RelayDiagnosticsContext.status(of: error).map { ["status": $0] } ?? [:]))
            }
        }.value
    }

    /// 啟用的一個階段:記開始、成功(毫秒)或失敗(固定原因代碼,不含錯誤原文)。
    private func step<Value>(_ stage: String, _ body: () async throws -> Value) async throws -> Value {
        guard let diagnostics else { return try await body() }
        let start = diagnostics.now
        diagnostics.emit(RelayDiagnosticEvent("enroll_stage_started", stage: stage))
        do {
            let value = try await body()
            diagnostics.emit(RelayDiagnosticEvent("enroll_stage_ok", stage: stage, value: diagnostics.milliseconds(since: start)))
            return value
        } catch {
            diagnostics.emit(RelayDiagnosticEvent(
                "enroll_stage_failed", reason: RelayDiagnosticsContext.reason(of: error), stage: stage,
                value: diagnostics.milliseconds(since: start), fields: RelayDiagnosticsContext.status(of: error).map { ["status": $0] } ?? [:]))
            throw error
        }
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}

/// 後台領憑證的 adapter:每次連線領一次(2 分鐘有效)。
public struct MemberRelayTickets: RelayTicketProviding {
    private let session: MemberSession
    private let keyHash: String
    private let deviceID: PushDeviceID
    private let onNotBound: (@Sendable () -> Void)?
    private let onUpdateRequired: (@Sendable () -> Void)?
    private let diagnostics: RelayDiagnosticsContext?

    /// - Parameter onNotBound: 後台說這位會員還沒綁定中繼時呼叫(上層據此隱藏中繼模式選項並重讀綁定)。
    /// - Parameter onUpdateRequired: 憑證回應標註會員的中繼版本過舊時呼叫(上層據此提示或自動更新,purrdr.ios#1312)。
    /// - Parameter diagnostics: 領憑證的開始、成功、失敗(HTTP 狀態碼與固定原因代碼,#1211);沒給就不記。
    public init(
        session: MemberSession, keyHash: String, deviceID: PushDeviceID, onNotBound: (@Sendable () -> Void)? = nil,
        onUpdateRequired: (@Sendable () -> Void)? = nil, diagnostics: RelayDiagnosticsContext? = nil
    ) {
        self.onUpdateRequired = onUpdateRequired
        self.diagnostics = diagnostics
        self.session = session
        self.keyHash = keyHash
        self.deviceID = deviceID
        self.onNotBound = onNotBound
    }

    public func ticket() async throws -> RelayTicketGrant {
        guard let diagnostics else { return try await fetchTicket() }
        let start = diagnostics.now
        diagnostics.emit(RelayDiagnosticEvent("ticket_started", fields: ["issued": diagnostics.nextTicket()]))
        do {
            let grant = try await fetchTicket()
            diagnostics.emit(RelayDiagnosticEvent(
                "ticket_ok", value: diagnostics.milliseconds(since: start), fields: ["provisioned": grant.relayURL == nil ? 0 : 1]))
            return grant
        } catch {
            diagnostics.emit(RelayDiagnosticEvent(
                "ticket_failed", reason: RelayDiagnosticsContext.reason(of: error), value: diagnostics.milliseconds(since: start),
                fields: RelayDiagnosticsContext.status(of: error).map { ["status": $0] } ?? [:]))
            throw error
        }
    }

    private func fetchTicket() async throws -> RelayTicketGrant {
        do {
            let grant = try await session.relayTicket(keyHash: keyHash, deviceID: deviceID)
            if grant.updateRequired { onUpdateRequired?() }
            return grant
        } catch let BackendError.backend(status, code, message) {
            // 後台的 HTTP 狀態碼與錯誤碼(只收已知的中繼錯誤碼,其他一律 `other`;不記訊息原文)。
            diagnostics?.emit(RelayDiagnosticEvent(
                "ticket_backend_error",
                reason: RelayDiagnosticsContext.backendCode(of: BackendError.backend(status: status, code: code, message: message)),
                fields: ["status": status]))
            switch code {
            case "relay_device_limit": throw RelayConnectionError.deviceLimit
            case "relay_not_bound":
                onNotBound?()
                throw RelayConnectionError.notBound
            case "relay_pairing_invalid": throw RelayConnectionError.pairingInvalid
            default: throw HostServiceError.unreachable
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch BackendError.signedOut {
            // 沒登入或登入失效不是「沒綁定」:原樣交給上層(不通知隱藏中繼模式)。
            throw BackendError.signedOut
        } catch {
            throw HostServiceError.unreachable
        }
    }
}

extension MemberSession: RelayPairingRegistering {
    public func register(keyHash: String, name: String?) async throws { try await registerRelayPairing(keyHash: keyHash, name: name) }
    public func revoke(keyHash: String) async throws { try await revokeRelayPairing(keyHash: keyHash) }
}

/// 主機服務這一端的真實實作:經現有的主機連線送 `relay.status`／`relay.install`(主機服務 0.58.0 起)。
public struct HostServiceRelayInstaller: RelayHostInstalling {
    let connection: HTTPSHostConnection
    /// 主機標註中繼需要更新時通知(與後台標註同樣處理,purrdr.ios#1312)。
    let onUpdateRequired: (@Sendable () -> Void)?

    public init(connection: HTTPSHostConnection, onUpdateRequired: (@Sendable () -> Void)? = nil) {
        self.connection = connection
        self.onUpdateRequired = onUpdateRequired
    }

    public func hostNoisePublicKey() async throws -> Data {
        let welcome = try await connection.hostServiceInfo()
        guard HostServiceFeature.relayMode.isAdvertised(in: welcome.features), let identity = welcome.hostIdentity,
              let key = Self.data(hex: identity.noisePublicKey), key.count == 32
        else { throw RelayEnrollmentError.hostLacksRelay }
        return key
    }

    public func installedKeyHash() async throws -> String? { try await status().keyHash }

    /// 讀主機的中繼狀態(`relay.status`);主機標註需要更新時同時通知 `onUpdateRequired`。
    public func status() async throws -> HostRelayStatus {
        let connection = connection
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) {
            try await connection.sendKeepingErrors { .relayStatus(.init(requestId: $0)) }
        }
        if case .errorMessage(let error) = reply { throw HTTPSHostConnection.error(for: error) }
        guard case .relayStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        let status = HostRelayStatus(result)
        if status.updateRequired { onUpdateRequired?() }
        return status
    }

    public func install(key: String, endpoints: RelayEndpoints) async throws {
        let connection = connection
        let pairing = HostServiceProtocol.RelayPairing(
            key: key, ticketEndpoint: endpoints.hostTicket.absoluteString)
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) {
            try await connection.sendKeepingErrors { .relayInstall(.init(requestId: $0, pairing: pairing)) }
        }
        if case .errorMessage(let error) = reply { throw HTTPSHostConnection.error(for: error) }
        guard case .relayInstallResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    /// 嚴格的 ASCII 十六進位解碼(與主機身分驗證共用同一份,不收正負號與非 ASCII)。
    package static func data(hex: String) -> Data? { HostIdentityVerifier.bytes(hex: hex) }
}
