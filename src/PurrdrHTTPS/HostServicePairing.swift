import Foundation
import PurrdrCore

/// 連線配對(`POST /v1/pair`、`POST /v1/pair/reveal`;規則見 purrdr.host 的 `fixtures/https-pairing-code/`)與撤銷自己的裝置權杖(`POST /v1/revoke`)。
public struct HostServicePairing: Sendable {
    private let http: any HostServiceHTTPSending
    private let sleep: Sleep
    private let now: @Sendable () -> ContinuousClock.Instant
    private var makeDeviceNonce: @Sendable () -> PairingNonce = { PairingNonce.random() }

    public init(
        http: any HostServiceHTTPSending = URLSessionHostServiceTransport(), sleep: @escaping Sleep = Sleeping.task,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.http = http
        self.sleep = sleep
        self.now = now
    }

    /// 只給 UI 測試替身:裝置亂數固定,畫面上的驗證碼才能寫進測試。
    package func fixingDeviceNonce(_ nonce: PairingNonce) -> HostServicePairing {
        var fixed = self
        fixed.makeDeviceNonce = { nonce }
        return fixed
    }

    /// 手動配對前看主機出示的 TLS 憑證(purrdr.ios#1569):位址已有指紋(QR)或不是 https 時不探測、視為不必確認。
    public func presentedTLS(of address: HostServiceAddress) async -> TLSPresentation {
        guard address.tlsPin == nil, address.url.scheme == "https" else { return .trusted }
        return await http.presentedTLS(of: address.url)
    }

    /// 以配對碼換這台主機的裝置權杖,直到算出驗證碼(`begin` 加 `reveal`)。`deviceName` 顯示在主機的裝置列表。
    /// 回傳的權杖一定還在等核准;`approval` 的驗證碼是這支裝置自己算的。
    /// `traffic` 有值時回報這次請求的位元組(數據用量,#353)。
    public func pair(
        address: HostServiceAddress, pairingCode: String, deviceName: String, traffic: TrafficRecording? = nil
    ) async throws -> PairedDevice {
        switch try await begin(address: address, pairingCode: pairingCode, deviceName: deviceName, traffic: traffic) {
        case .started(let started): return try await reveal(started, traffic: traffic)
        case .outdated: throw HostPairingError.hostServiceOutdated
        }
    }

    /// 兌換配對碼的結果。
    public enum Begun: Sendable {
        case started(Started)
        /// 回應不是「待核准」加合法的主機亂數:停止。權杖只能拿去請主機作廢。
        case outdated(PairedDevice)
    }

    /// 兌換了配對碼、還沒揭露亂數的配對。權杖在揭露並核准之前不能用。
    public struct Started: Sendable {
        public let approvalID: String?
        fileprivate let address: HostServiceAddress
        package let device: PairedDevice
        fileprivate let deviceNonce: PairingNonce
        fileprivate let receivedAt: ContinuousClock.Instant
    }

    /// 第 1、2 步(`POST /v1/pair`):送出承諾,只接受「待核准」加合法的主機亂數。
    /// 送出之後失敗不重送:重新配對要由使用者的動作觸發。
    public func begin(
        address: HostServiceAddress, pairingCode: String, deviceName: String, traffic: TrafficRecording? = nil
    ) async throws -> Begun {
        guard let binding = HTTPSPairingCode.binding(address: address.url.absoluteString, tlsPin: address.tlsPin) else {
            throw HostPairingError.addressNotSupported
        }
        let deviceNonce = makeDeviceNonce()
        let body = try JSONEncoder().encode(HostServiceProtocol.PairRequest(
            pairingCode: pairingCode, deviceName: deviceName, deviceApproval: true,
            commitment: HTTPSPairingCode.commitment(binding: binding, deviceNonce: deviceNonce).lowercaseHex))
        traffic?(.sent, body.count)
        let response = try await http.post(address.pairURL, bearerToken: nil, body: body, tlsPin: address.tlsPin)
        let receivedAt = now()
        traffic?(.received, response.body.count)
        guard response.status == 200 else { throw Self.error(from: response) }
        // 200 卻不是配對回應:這個位址上的不是主機服務(例如一般網頁)。
        guard let paired = try? JSONDecoder().decode(HostServiceProtocol.PairResponse.self, from: response.body) else {
            throw HostServiceError.notHostService
        }
        guard let approval = paired.approval, approval.status == .pending, let hostNonce = approval.hostNonce.flatMap(PairingNonce.init(hex:)) else {
            return .outdated(PairedDevice(
                deviceID: paired.deviceId, deviceToken: paired.deviceToken, readOnly: paired.readOnly,
                approval: paired.approval.map(DeviceApproval.init) ?? .approved))
        }
        let code = HTTPSPairingCode.verificationCode(binding: binding, deviceNonce: deviceNonce, hostNonce: hostNonce)
        return .started(Started(
            approvalID: approval.approvalId, address: address,
            device: PairedDevice(
                deviceID: paired.deviceId, deviceToken: paired.deviceToken, readOnly: paired.readOnly,
                approval: .pending(code: code, expiresAt: approval.expiresAt, approvalID: approval.approvalId)),
            deviceNonce: deviceNonce, receivedAt: receivedAt))
    }

    /// 一次揭露請求的期限。
    static let revealRequestTimeout: Duration = .seconds(10)
    /// 從收到主機亂數起算,不再送新的揭露的時間;主機 30 秒沒收到就作廢。
    static let revealSendingLimit: Duration = .seconds(25)
    /// 從收到主機亂數起算,還沒有結果就結束。
    static let revealResultLimit: Duration = .seconds(30)
    static let revealRetryDelay: Duration = .seconds(1)
    static let defaultRetryAfterSeconds = 5

    /// 第 3、4 步(`POST /v1/pair/reveal`):揭露亂數,主機接受後交出驗證碼。暫時連不上與限流以同一個亂數重送。
    public func reveal(_ started: Started, traffic: TrafficRecording? = nil) async throws -> PairedDevice {
        let body = try JSONEncoder().encode(HostServiceProtocol.PairReveal(deviceNonce: started.deviceNonce.hex))
        let remaining = Self.revealResultLimit - started.receivedAt.duration(to: now())
        guard remaining > .zero else { throw HostPairingError.timedOut }
        do {
            return try await HostCommandDeadline.run(remaining, sleep: sleep) { [self] in
                while started.receivedAt.duration(to: now()) < Self.revealSendingLimit {
                    guard let delay = try await sendReveal(started, body: body, traffic: traffic) else { return started.device }
                    guard started.receivedAt.duration(to: now()) + delay < Self.revealSendingLimit else { break }
                    try await sleep(delay)
                }
                throw HostPairingError.timedOut
            }
        } catch HostCommandError.deadlineExceeded {
            throw HostPairingError.timedOut
        }
    }

    /// 送一次揭露。主機接受(仍在等核准)回 `nil`,要重送回還要等多久;其他結果丟錯誤。
    private func sendReveal(_ started: Started, body: Data, traffic: TrafficRecording?) async throws -> Duration? {
        let (http, address, token) = (http, started.address, started.device.deviceToken)
        let response: HostServiceHTTPResponse
        traffic?(.sent, body.count)
        do {
            response = try await HostCommandDeadline.run(Self.revealRequestTimeout, sleep: sleep) {
                try await http.post(address.pairRevealURL, bearerToken: token, body: body, tlsPin: address.tlsPin)
            }
        } catch HostCommandError.deadlineExceeded {
            return Self.revealRetryDelay
        } catch let error as HostServiceError where Self.isTransient(error) {
            try Task.checkCancellation()
            return Self.revealRetryDelay
        }
        traffic?(.received, response.body.count)
        switch response.status {
        case 200:
            switch (try? JSONDecoder().decode(HostServiceProtocol.PairApproval.self, from: response.body))?.status {
            case .pending: return nil
            case .denied: throw HostPairingError.denied
            case .expired: throw HostPairingError.expired
            case .approved, .unrecognized, nil: throw HostPairingError.stopped
            }
        case 429: return .seconds(max(1, response.retryAfterSeconds ?? Self.defaultRetryAfterSeconds))
        case 500...599: return Self.revealRetryDelay
        default: throw HostPairingError.stopped
        }
    }

    private static func isTransient(_ error: HostServiceError) -> Bool {
        switch error {
        case .unreachable, .connectionLost, .hostServiceNotRunning, .notOnTailnet, .hostNotFound: true
        default: false
        }
    }

    /// 新裝置查自己的核准狀態(`GET /v1/pair/status`);主機給的驗證碼不帶回。限流(429)與連不上丟錯誤,呼叫端稍後再問,不當成拒絕;
    /// 權杖不認得或已撤銷(401)丟 `HostServiceError` 的需要配對種類。
    public func approvalStatus(
        address: HostServiceAddress, deviceToken: String, traffic: TrafficRecording? = nil
    ) async throws -> DeviceApproval {
        let response = try await http.get(address.pairStatusURL, bearerToken: deviceToken, tlsPin: address.tlsPin)
        traffic?(.received, response.body.count)
        guard response.status == 200 else { throw Self.error(from: response) }
        guard let approval = try? JSONDecoder().decode(HostServiceProtocol.PairApproval.self, from: response.body) else {
            throw HostServiceError.notHostService
        }
        return DeviceApproval(approval)
    }

    /// 請主機服務撤銷這支裝置的權杖(刪除主機時)。權杖已失效也算成功。
    public func revoke(address: HostServiceAddress, deviceToken: String, traffic: TrafficRecording? = nil) async throws {
        let response = try await http.post(address.revokeURL, bearerToken: deviceToken, body: nil, tlsPin: address.tlsPin)
        traffic?(.received, response.body.count)
        try Self.checkRevoked(response)
    }

    /// 一次作廢請求的期限。
    static let discardRequestTimeout: Duration = .seconds(4)
    static let discardRetryDelay: Duration = .seconds(1)

    /// 請主機作廢還在等核准的權杖(離開或失敗時)。主機忙、逾時或斷線再試一次;其他結果(例如舊版主機服務不支援)不重試。
    public func discardPending(address: HostServiceAddress, deviceToken: String, traffic: TrafficRecording? = nil) async throws {
        guard try await !sendDiscard(address: address, deviceToken: deviceToken, traffic: traffic) else { return }
        try await sleep(Self.discardRetryDelay)
        guard try await !sendDiscard(address: address, deviceToken: deviceToken, traffic: traffic) else { return }
        throw HostServiceError.unreachable
    }

    /// 送一次作廢。主機處理了回 `true`,可以再試回 `false`,其他結果丟錯誤。
    private func sendDiscard(address: HostServiceAddress, deviceToken: String, traffic: TrafficRecording?) async throws -> Bool {
        let http = http
        let response: HostServiceHTTPResponse
        do {
            response = try await HostCommandDeadline.run(Self.discardRequestTimeout, sleep: sleep) {
                try await http.post(address.revokeURL, bearerToken: deviceToken, body: nil, tlsPin: address.tlsPin)
            }
        } catch HostCommandError.deadlineExceeded {
            return false
        } catch let error as HostServiceError where Self.isTransient(error) {
            try Task.checkCancellation()
            return false
        }
        traffic?(.received, response.body.count)
        if (500...599).contains(response.status) { return false }
        try Self.checkRevoked(response)
        return true
    }

    private static func checkRevoked(_ response: HostServiceHTTPResponse) throws {
        guard !(200..<300).contains(response.status) else { return }
        let error = error(from: response)
        guard (error as? HostServiceError)?.requiresPairing == true else { throw error }
    }

    private static func error(from response: HostServiceHTTPResponse) -> any Error {
        guard let message = try? JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: response.body),
              case .errorMessage(let error) = message
        else { return HostServiceError.notHostService }
        switch HTTPSHostConnection.error(for: error) {
        case HostServiceError.protocolVersionUnsupported(let supported):
            let current = HostServiceProtocol.version
            return HostServiceError.protocolVersionUnsupported(supported: supported.map { min(max($0, current - 1), current + 1) })
        case let known as HostServiceError: return known
        default: return HostServiceError.unexpectedResponse
        }
    }
}
