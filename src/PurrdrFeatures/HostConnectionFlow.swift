import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

/// 連線流程所在的階段(從主機編輯頁抽出，#340)。
public enum HostConnectionPhase: Equatable {
    case editing
    case testing
    /// 第一次連到這台主機:請使用者確認主機身分(TOFU)。
    case confirmHostKey(HostKeyFingerprint)
    /// 手動輸入位址配對,主機出示的 TLS 憑證不被系統信任:請使用者確認它的公鑰指紋(比照 SSH 第一次連線,purrdr.ios#1569)。
    case confirmTLSFingerprint(TLSKeyFingerprint)
    /// 主機出示的 key 與已存的不同。
    case hostKeyChanged(presented: HostKeyFingerprint, pinned: HostKeyFingerprint)
    /// 主機的 herdr 低於 0.9.5,可在確認後更新。
    case needsUpdate(HerdrVersion)
    case updating
    /// herdr 已更新，但執行中的伺服器還是舊版(Windows 沒有 live handoff):請使用者在主機上重啟伺服器再測試。
    case restartServerRequired
    case tested(HostProbeReport)
    /// HTTPS 主機：配對(或用存著的權杖)後連上主機服務。
    case connected(HostServiceCheck)
    /// HTTPS 主機:新裝置等已核准的裝置或主機終端機確認(#904)。`code` 是這支裝置自己算出、要輸入到那裡的 6 位數驗證碼。
    case awaitingApproval(code: String?)
    case failed(DisplayedError)

    /// 停在新裝置核准的等待(#904)。
    public var isAwaitingApproval: Bool { if case .awaitingApproval = self { true } else { false } }
}

/// 編輯器作用在已存主機的哪一組連線方式(#1269):編輯某一組、或新增一組(附在最後、不改目前使用)。
/// 沒有目標時編輯的是目前使用那一組。
public enum HostConnectionTarget: Equatable, Sendable {
    case edit(ConnectionID)
    case add(ConnectionID)
}

/// HTTPS 主機的連線測試結果。
public struct HostServiceCheck: Equatable, Sendable {
    /// `nil`:連上了,但主機的 herdr 還沒準備好(#1580)。
    public var herdrVersion: String?
    public var agentCount: Int
    /// 這次配對成唯讀;用存著的權杖測試時不知道(`nil`)。
    public var readOnly: Bool?
}

/// SSH 主機的草稿：pin 是這次流程中信任的指紋。
package struct SSHConnectionDraft: Equatable {
    package var settings: HostConfiguration.SSHSettings
    /// OpenSSH 的登入方式;Tailscale SSH 為 `nil`。
    package var authentication: HostConfiguration.OpenSSHAuthentication?
    /// 這次輸入的祕密;`nil` = 不需要或沿用已存的。
    package var secret: HostSecret?

    package init(
        settings: HostConfiguration.SSHSettings, authentication: HostConfiguration.OpenSSHAuthentication? = nil, secret: HostSecret? = nil
    ) {
        self.settings = settings
        self.authentication = authentication
        self.secret = secret
    }

    package var method: HostConfiguration.ConnectionMethod { authentication == nil ? .tailscaleSSH : .openSSH }

    package var connection: HostConfiguration.Connection {
        authentication.map { .openSSH(settings, authentication: $0) } ?? .tailscaleSSH(settings)
    }
}

/// 要測試與儲存的一台主機(名稱加連線設定)。
package struct HostConnectionDraft: Equatable {
    package enum Connection: Equatable {
        case ssh(SSHConnectionDraft)
        /// 配對碼 `nil` = 沿用存著的權杖。
        case https(HostServiceAddress, pairingCode: String?)

        /// 與已存主機的設定相同(不看 host key pin 與祕密)。
        package func sameSettings(as saved: HostConfiguration.Connection) -> Bool {
            switch self {
            case .ssh(let ssh):
                ssh.settings.endpoint == saved.ssh?.endpoint && ssh.settings.herdr == saved.ssh?.herdr
                    && ssh.authentication == saved.authentication
            case .https(let address, _):
                address == saved.hostService
            }
        }
    }

    package var name: String
    package var connection: Connection

    package init(name: String, connection: Connection) {
        self.name = name
        self.connection = connection
    }
}

/// 連線測試、主機身分確認、herdr 版本檢查與儲存(權杖、Keychain)。主機編輯頁與新增主機引導共用(#340)。
///
/// 流程不知道欄位長什麼樣：呼叫端把目前的草稿交進來。測試後草稿有任何不同就不能儲存。
/// 第一次連線先讓使用者確認主機身分，確認後才登入;指紋改變時阻擋、不能略過。
@MainActor
@Observable
package final class HostConnectionFlow {
    package var phase: HostConnectionPhase = .editing {
        didSet { if case .failed = phase {} else { failureDetails = nil; failureDiagnosis = nil; failureNeedsNewCode = false } }
    }
    /// 連線失敗的分段診斷(#898):哪一段出問題、下一步;新增主機引導與主機編輯頁共用。其他失敗(儲存失敗等)沒有。
    package private(set) var failureDiagnosis: ConnectionDiagnosis?
    /// 失敗說明裡不放的原始內容(函式庫的錯誤字串、herdr 的回覆):畫面收進預設收合的「詳細資訊」(#359)。
    package private(set) var failureDetails: String?

    package private(set) var failureNeedsNewCode = false
    /// HTTPS 主機的 herdr 太舊、而主機服務能代為更新時(#1733);沒有這項能力是 `nil`,畫面維持原本的說明。
    package private(set) var herdrUpdate: HerdrRemoteUpdateModel?
    /// 更新用的連線:換一次測試或這個流程不在了就永久關閉,不留著重撥的連線。
    @ObservationIgnored private var herdrUpdateLease: HerdrUpdateLease?
    /// 測出 herdr 太舊的那台主機的位址。
    private var herdrUpdateAddress: HostServiceAddress?

    /// 畫面上填的仍是測過的那台主機時,才給它的更新內容(改了位址就不能按到舊主機的更新)。
    package func herdrUpdate(for draft: HostConnectionDraft?) -> HerdrRemoteUpdateModel? {
        guard case .https(let address, _) = draft?.connection, address == herdrUpdateAddress else { return nil }
        return herdrUpdate
    }
    @ObservationIgnored package var reportUnknown: @MainActor (Set<InterpretationKind>) -> Void = { _ in }

    private func fail(_ error: any Error, connection: HostConfiguration.ConnectionMethod, authentication: HostConfiguration.OpenSSHAuthentication? = nil, host: String? = nil) {
        let diagnosis = ConnectionDiagnosis(method: connection, host: host, error: error)
        fail(
            DisplayedError(error: error, connection: connection, authentication: authentication),
            details: diagnosis.rawReason, diagnosis: diagnosis)
    }

    private func fail(_ message: String, error: any Error) {
        fail(DisplayedError(message, error: error), details: error.localizedDescription, diagnosis: nil)
    }

    /// 失敗狀態的唯一寫入點:說明、進階資訊與診斷一起設定。
    private func fail(_ message: DisplayedError, details: String?, diagnosis: ConnectionDiagnosis?) {
        phase = .failed(message)
        failureDetails = details
        failureDiagnosis = diagnosis
    }

    @ObservationIgnored private let store: any HostStore
    @ObservationIgnored private let existing: HostConfiguration?
    /// 作用的連線方式(沒有 = 目前使用那組);權杖、釘選與儲存都以它為準。
    @ObservationIgnored private let target: HostConnectionTarget?
    @ObservationIgnored private let credentials: HostCredentials
    @ObservationIgnored private let hostService: HostServiceAccess
    /// 連線測試的期限計時用(測試注入)。
    @ObservationIgnored private let sleep: Sleep
    @ObservationIgnored private let makeChannel:
        @MainActor (SSHEndpoint, HostKeyFingerprint?, @escaping SSHCredentialProvider) -> any HostChannel
    /// 新主機在流程開始時就決定 id:同意(以主機 id 記)要對得上儲存後的主機。
    @ObservationIgnored package let hostID: UUID
    /// 這次流程中使用者確認過的指紋，以及它屬於哪個端點。
    @ObservationIgnored package var accepted: (fingerprint: HostKeyFingerprint, endpoint: SSHEndpoint)?
    /// 這次流程中使用者確認過的 TLS 指紋,以及它屬於哪個位址(只對那個位址有效)。
    @ObservationIgnored private var acceptedTLSPin: (address: HostServiceAddress, pin: TLSKeyFingerprint)?
    @ObservationIgnored private var tested: (draft: HostConnectionDraft, operatingSystem: HostOperatingSystem?)?
    /// 這次測試的配對碼主機已經收下:之後失敗又沒有可沿用的配對,就要拿新的碼。
    @ObservationIgnored private var hostTookCode = false
    /// 這次流程中配對拿到的權杖(配對碼只能用一次，再測沿用)。
    @ObservationIgnored private var pairing: Pairing?
    package private(set) var approvalID: String?
    package private(set) var approvalIDs: Set<String> = []
    /// 最近一次成功的 HTTPS 連線測試之後要記下的主機身分指紋(purrdr.ios#903):已存且位址沒變的沿用,第一次配對是這次看到的。
    @ObservationIgnored private var testedIdentity: HostKeyFingerprint?
    @ObservationIgnored package private(set) var attempt = 0

    /// 數據用量(#353):依這台主機的 id 取得計量入口;連線測試、更新 herdr、配對與撤銷的流量記在即將儲存(或已存)的這台主機底下。
    @ObservationIgnored package var traffic: ((UUID) -> TrafficRecording)?
    private var recorder: TrafficRecording? { traffic?(hostID) }

    /// 連線方式的憑證生命週期(#1383):配對換新、這組被換掉、取消未存的配對時,舊權杖的退役都經它
    /// (共用權杖、撥號互斥、期限、失敗標孤兒的規則只在那裡)。composition root 建立的唯一實例,由 `HostScreens` 以 initializer 傳進來、
    /// 之後不換、沒有預設值也不自建。
    @ObservationIgnored let connectionCredentials: ConnectionCredentials

    private func metered(_ channel: any HostChannel) -> any HostChannel {
        (channel as? SSHHostChannel)?.attachTraffic(recorder)
        return channel
    }

    package init(
        store: any HostStore, existing: HostConfiguration? = nil, dependencies: HostConnectionDependencies,
        target: HostConnectionTarget? = nil, sleep: Sleep? = nil
    ) {
        let credentials = dependencies.sshCredentials
        let hostService = dependencies.hostService
        let makeChannel = dependencies.makeChannel
        self.sleep = sleep ?? dependencies.flowSleep
        self.store = store
        self.existing = existing
        self.target = target
        self.credentials = credentials
        self.hostService = hostService
        self.makeChannel = makeChannel
        connectionCredentials = dependencies.credentialLifecycle
        hostID = existing?.id ?? UUID()
    }

    /// 這次流程作用的連線方式識別:權杖存放的鍵。新主機是舊式識別(由主機 id 推出)。
    package var entryID: ConnectionID {
        switch target {
        case .edit(let id)?, .add(let id)?: id
        case nil: existing?.currentConnectionID ?? .legacy(for: hostID)
        }
    }

    private var isAdding: Bool { if case .add? = target { true } else { false } }

    /// 已存的、這次要編輯的那組連線(新增或新主機沒有)。
    private var existingEntry: HostConnectionEntry? {
        guard !isAdding else { return nil }
        return existing?.connections.first { $0.id == entryID }
    }

    // MARK: - 狀態

    /// 最近一次測試成功，而且之後沒有改過任何欄位。
    package func canSave(_ draft: HostConnectionDraft?) -> Bool {
        guard let tested, let draft else { return false }
        switch phase {
        case .tested, .connected: return tested.draft == draft
        case .needsUpdate:
            // 只有 SSH:HTTPS 的儲存還需要配對好的權杖。
            if case .ssh = tested.draft.connection { return tested.draft == draft }
            return false
        default: return false
        }
    }

    /// 測試時偵測到的主機作業系統。
    package var testedOperatingSystem: HostOperatingSystem? { tested?.operatingSystem }

    /// 重新開始一次進行中的動作(測試、加入公鑰);之前還在跑的結果不算。回傳這次的編號。
    package func beginAttempt() -> Int {
        attempt += 1
        herdrUpdate = nil
        herdrUpdateLease = nil
        herdrUpdateAddress = nil
        return attempt
    }

    /// 這個動作是不是仍是最新的一次。
    package func isCurrent(_ attempt: Int) -> Bool { attempt == self.attempt }

    // MARK: - 動作

    /// 連線測試：主機 OS、herdr 版本、snapshot、agent 整合。
    package func test(_ draft: HostConnectionDraft) async {
        guard case .ssh(let ssh) = draft.connection else { return await testHostService(draft) }
        let current = beginAttempt()
        phase = .testing
        let channel = metered(makeChannel(ssh.settings.endpoint, ssh.settings.hostKeyPin, credential(for: ssh)))
        let result: Result<HostProbeReport, any Error>
        do {
            result = .success(try await HostProbe(channel: channel, herdr: ssh.settings.herdr).run())
        } catch {
            result = .failure(error)
        }
        await channel.disconnect()
        // 測試期間使用者取消或又按了一次：舊的結果不算。
        guard current == attempt else { return }
        switch result {
        case .success(let report):
            tested = (draft, report.operatingSystem)
            phase = .tested(report)
        case .failure(SSHConnectionError.hostKeyUnverified(let presented)):
            // Tailscale SSH 的身分已由 tailnet 確認:第一次連線自動記住出示的 key(仍 pin),不問使用者。
            // 只在還沒有 pin 時才會走到這裡;key 之後變了仍是 `hostKeyChanged`,照舊擋下。
            if ssh.method == .tailscaleSSH, ssh.settings.hostKeyPin == nil, existing?.needsReconfirmation(of: entryID) != true {
                accepted = (presented, ssh.settings.endpoint)
                var remembered = ssh
                remembered.settings.hostKeyPin = presented
                return await test(HostConnectionDraft(name: draft.name, connection: .ssh(remembered)))
            }
            phase = .confirmHostKey(presented)
        case .failure(SSHConnectionError.hostKeyChanged(let presented, let pinned)):
            phase = .hostKeyChanged(presented: presented, pinned: pinned)
        case .failure(HostProbeError.herdrOutdated(let version)):
            // 連得上、登入也過了:仍可儲存,主機上的其他工具照常能用(#1716)。
            tested = (draft, nil)
            phase = .needsUpdate(version)
        case .failure(let error):
            fail(error, connection: ssh.method, authentication: ssh.authentication, host: ssh.settings.endpoint.host)
        }
    }

    /// herdr 更新的結果(#1492):明確的值,呼叫端不從 `phase` 反推。
    package enum HerdrUpdateResult: Equatable {
        /// 更新完成,重新測試通過。
        case updated
        /// herdr 已夠新,什麼都沒做。
        case notNeeded
        /// Windows 的 herdr 伺服器沒有 live handoff:請使用者在主機上重啟再測試。
        case restartRequired
        case failed(DisplayedError)
    }

    /// `herdr update` 成功交接之後呼叫:主機清單立刻重讀版本,不等定期重讀。
    package var onHerdrUpdated: (@MainActor () -> Void)?

    /// 連線測試,herdr 太舊才更新,更新後重測;結果是明確的值(主機頁的更新 herdr 頁用)。
    package func ensureHerdrUpToDate(_ draft: HostConnectionDraft) async -> HerdrUpdateResult {
        await test(draft)
        switch phase {
        case .needsUpdate: return await updateOutdatedHerdr(draft)
        case .tested, .connected: return .notNeeded
        case .editing, .testing, .confirmHostKey, .confirmTLSFingerprint, .hostKeyChanged, .updating, .restartServerRequired, .awaitingApproval, .failed:
            return herdrUpdateResult(after: phase)
        }
    }

    /// 已經測出 herdr 太舊(`phase == .needsUpdate`)之後的更新:執行更新,能重測就重測(編輯頁確認後也走這裡)。
    package func updateOutdatedHerdr(_ draft: HostConnectionDraft) async -> HerdrUpdateResult {
        guard case .needsUpdate = phase else { return .notNeeded }
        guard await updateHerdr(draft) else { return herdrUpdateResult(after: phase) }
        onHerdrUpdated?()
        await test(draft)
        return herdrUpdateResult(after: phase)
    }

    /// 更新(與重測)之後停在的階段對應的結果;每個階段明列,沒有預設分支。
    private func herdrUpdateResult(after phase: HostConnectionPhase) -> HerdrUpdateResult {
        switch phase {
        case .tested, .connected: .updated
        case .restartServerRequired: .restartRequired
        case .failed(let error): .failed(error)
        case .needsUpdate:
            .failed(DisplayedError(String(localized: "herdr is still too old. Try again."), category: "HerdrUpdate", code: "stillOutdated"))
        case .confirmHostKey, .confirmTLSFingerprint, .hostKeyChanged:
            .failed(DisplayedError(
                String(localized: "Purrdr couldn’t confirm this host. Open the connection to check it first."), category: "HerdrUpdate", code: "identity"))
        case .editing, .testing, .updating, .awaitingApproval:
            .failed(DisplayedError(String(localized: "Couldn’t update herdr. Try again."), category: "HerdrUpdate", code: "incomplete"))
        }
    }

    /// HTTPS 主機：有配對碼就先配對換權杖(同一個配對碼只換一次),沒有就用存著的權杖;再連上主機服務讀一次 Agent 列表。
    private func testHostService(_ draft: HostConnectionDraft) async {
        guard case .https(let typedAddress, let pairingCode) = draft.connection else { return }
        let address = pinningAcceptedTLS(typedAddress)
        let current = beginAttempt()
        hostTookCode = false
        phase = .testing
        // 手動配對(沒有 QR 的指紋)第一次連線:憑證不被系統信任就先問使用者,確認前不送配對碼。
        if pairingCode != nil, pairing?.address != address {
            if case .untrusted(let presented) = await hostService.pairing.presentedTLS(of: address) {
                guard current == attempt else { return }
                phase = .confirmTLSFingerprint(presented)
                return
            }
            guard current == attempt else { return }
        }
        let result: Result<HostServiceCheck, any Error>
        var identity: HostKeyFingerprint?
        var updater: (any HerdrUpdating)?
        var lease: HerdrUpdateLease?
        do {
            guard var pairedToken = try await deviceToken(address: address, pairingCode: pairingCode, attempt: current) else { return }
            // 新裝置核准(#904):權杖還在等已核准的裝置或主機終端機確認時,停在「等待核准」直到有結果;不受連線測試的期限限制。
            if case .pending(let code, _, _) = pairedToken.approval {
                guard try await awaitApproval(address: address, deviceToken: pairedToken.deviceToken, code: code, attempt: current) else { return }
                pairedToken.approval = .approved
                phase = .testing
            }
            let testToken = pairedToken
            let connection = hostService.makeConnection(
                address, .fixed(testToken.deviceToken, ref: ConnectionRef(slot: ConnectionSlot(host: hostID, connection: entryID), method: .https)))
            (connection as? HTTPSHostConnection)?.attachTraffic(recorder)
            // 主機身分釘選(purrdr.ios#903):已存、位址沒變、不用重新確認的主機要對得上記下的指紋;其餘是第一次配對,記下這次看到的。
            let pinning = (connection as? HTTPSHostConnection)?.identityPinning
            pinning?.configure(pin: identityPin(for: address))
            let snapshot: HostSnapshot?
            do {
                snapshot = try await withTestDeadline { try await HerdrClient(connection: connection).snapshot() }
                // 主機能代為更新的話,之後同一條連線(斷開後會重撥)拿來查與更新。
                if await connection.hostAdvertises(.herdrUpdate) == true {
                    updater = connection as? any HerdrUpdating
                    lease = HerdrUpdateLease { Task { await (connection as? HTTPSHostConnection)?.retire() } }
                }
                await connection.disconnect()
            } catch HostServiceError.herdrUnavailable {
                // 連上了、只差 herdr(#1580):測試通過,之後由「還差一步」安裝或啟動。
                snapshot = nil
                await connection.disconnect()
            } catch {
                await connection.disconnect()
                throw error
            }
            // 與 SSH 的連線測試相同的最低版本;主機服務不代為更新，請使用者在主機上更新。
            if let version = snapshot.flatMap({ HerdrVersion($0.version) }), version < .minimumSupported { throw HostProbeError.herdrOutdated(version) }
            identity = pinning?.pin
            result = .success(HostServiceCheck(
                herdrVersion: snapshot?.version, agentCount: snapshot?.agents.count ?? 0, readOnly: testToken.readOnly))
        } catch {
            result = .failure(error)
        }
        guard current == attempt else { return }
        switch result {
        case .success(let check):
            tested = (draft, nil)
            testedIdentity = identity
            phase = .connected(check)
        case .failure(HostProbeError.herdrOutdated(let version)):
            herdrUpdateLease = lease
            herdrUpdateAddress = typedAddress
            herdrUpdate = updater.map { HerdrRemoteUpdateModel(host: $0, sleep: sleep, reportUnknown: reportUnknown) }
            phase = .needsUpdate(version)
        // 身分和記下的不一樣:沿用 SSH 的「主機身分變了」畫面,不能略過(purrdr.ios#903)。
        case .failure(HostServiceError.hostIdentityChanged(let presented, let pinned)):
            phase = .hostKeyChanged(presented: presented, pinned: pinned)
        case .failure(let error as DeviceApprovalFlowError):
            pairing = nil
            fail(error.message, error: error)
            failureNeedsNewCode = true
        case .failure(let error):
            fail(error, connection: .https, host: address.hostName)
            failureNeedsNewCode = switch error {
            case HostServiceError.pairingCodeInvalid, HostServiceError.pairingCodeExpired, HostServiceError.tlsKeyChanged: true
            case HostPairingError.addressNotSupported: false  // 配對碼還沒送出
            case is HostPairingError: true
            default: hostTookCode && pairingCode.flatMap { reusablePairing(address: address, code: $0) } == nil
            }
            if case HostServiceError.tlsKeyChanged = error { acceptedTLSPin = nil }
        }
    }

    /// 位址沒有指紋、而使用者在這次流程中確認過同一個位址的指紋時,帶上那把指紋。
    private func pinningAcceptedTLS(_ address: HostServiceAddress) -> HostServiceAddress {
        guard address.tlsPin == nil, let acceptedTLSPin, acceptedTLSPin.address.url == address.url else { return address }
        var pinned = address
        pinned.tlsPin = acceptedTLSPin.pin
        return pinned
    }

    /// 這個位址要比對的已記下身分:只看正在編輯的這一組自己記下的(#1379、J1);新增一組、換了位址、要重新確認的是第一次配對,不比對。
    private func identityPin(for address: HostServiceAddress) -> HostKeyFingerprint? {
        guard let existing, !isAdding, !existing.needsReconfirmation(of: entryID) else { return nil }
        guard existingEntry?.connection.hostService == address || existing.previousConnection(.https)?.hostService == address else { return nil }
        return existing.identityPin(of: entryID)
    }

    /// HTTPS 連線測試每一步(配對、讀 Agent 列表)的期限(#728)。與 `HostCommandDeadline.probe`(10 秒)同風格，
    /// 但多給 5 秒:配對換權杖與第一次連線都要先完成 TLS 握手,Tailscale 剛喚醒時比一般探測慢。
    /// 比系統 URLSession 的請求逾時(15 秒)不長，所以系統先逾時時照原本的錯誤，這裡是兜底(DNS 卡住、握手後不回應)。
    package static let hostServiceTestDeadline: Duration = .seconds(15)

    /// 期限到丟 `HostServiceError.unreachable`;不等 `operation` 配合結束(它可能卡在不會取消的等待)。
    private func withTestDeadline<Value: Sendable>(_ operation: @escaping @MainActor @Sendable () async throws -> Value) async throws -> Value {
        let sleep = sleep
        let race = TestDeadlineRace<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                race.start(continuation)
                race.track(Task { @MainActor in
                    do { race.finish(.success(try await operation())) } catch { race.finish(.failure(error)) }
                })
                race.track(Task {
                    guard (try? await sleep(Self.hostServiceTestDeadline)) != nil, !Task.isCancelled else { return }
                    race.finish(.failure(HostServiceError.unreachable))
                })
            }
        } onCancel: {
            race.finish(.failure(CancellationError()))
        }
    }

    /// 測試用的權杖：這次的配對碼換得的，或已存主機的。換了位址或配對碼重新配對時，前一次拿到的權杖請主機撤銷。
    /// 存著的權杖能不能用在這個位址:同一個位址,或從中繼改回先前備份的那個 HTTPS 位址(同一台主機)。
    private func reusesToken(of connection: HostConfiguration.Connection, at address: HostServiceAddress) -> Bool {
        if connection.hostService == address { return true }
        if case .relay = connection, let existing { return existing.previousConnection(.https)?.hostService == address }
        return false
    }

    /// 同一個位址與配對碼、主機已收下揭露且沒作廢的配對:再測試時沿用。
    private func reusablePairing(address: HostServiceAddress, code: String) -> Pairing? {
        guard let pairing, pairing.isRevealed, !pairing.isVoided, pairing.address == address, pairing.code == code else { return nil }
        return pairing
    }

    /// 換了流程(取消或又按了一次)回 `nil`。
    private func deviceToken(address: HostServiceAddress, pairingCode: String?, attempt current: Int) async throws -> TestToken? {
        guard let code = pairingCode else {
            // 只有位址沒變的那一組才沿用它存著的權杖:改了位址就必須重新配對,舊權杖不能送到新位址。
            guard let existing, !existing.needsReconfirmation(of: entryID), let entry = existingEntry, reusesToken(of: entry.connection, at: address),
                let token = try hostService.tokens.deviceToken(for: existing.id, connection: entry.id)
            else { throw HostServiceError.notPaired }
            return TestToken(deviceToken: token, readOnly: nil)
        }
        if let pairing = reusablePairing(address: address, code: code) {
            return TestToken(deviceToken: pairing.device.deviceToken, readOnly: pairing.device.readOnly, approval: pairing.device.approval)
        }
        discardPendingPairing()
        let (service, deviceName, traffic) = (hostService.pairing, hostService.deviceName, recorder)
        let started = try await withTestDeadline { [self] in
            switch try await service.begin(address: address, pairingCode: code, deviceName: deviceName, traffic: traffic) {
            case .started(let started):
                hostTookCode = true
                guard !Task.isCancelled else {
                    retire(Pairing(address: address, code: code, device: started.device))
                    throw CancellationError()
                }
                return started
            case .outdated(let device):
                hostTookCode = true
                retire(Pairing(address: address, code: code, device: device))
                throw HostPairingError.hostServiceOutdated
            }
        }
        let begun = Pairing(address: address, code: code, device: started.device)
        guard current == attempt else {
            retire(begun)
            return nil
        }
        discardUnsavedPairing()
        pairing = begun
        approvalID = started.approvalID
        if let id = approvalID { approvalIDs.insert(id) }
        let device: PairedDevice
        do { device = try await service.reveal(started, traffic: traffic) } catch {
            guard current == attempt else { return nil }
            switch error {
            case HostPairingError.denied:
                pairing = nil
                throw DeviceApprovalFlowError.denied
            case HostPairingError.expired:
                pairing = nil
                throw DeviceApprovalFlowError.expired
            default:
                discardUnsavedPairing()
                throw error
            }
        }
        guard current == attempt else { return nil }
        pairing = Pairing(address: address, code: code, device: device, isRevealed: true)
        return TestToken(deviceToken: device.deviceToken, readOnly: device.readOnly, approval: device.approval)
    }

    /// 新裝置核准輪詢的間隔(主機的查詢入口有限流,不要太密)。
    package nonisolated static let approvalPollInterval: Duration = .seconds(2)
    /// 輪詢次數上限:主機 10 分鐘後作廢,多留一點緩衝;到了還沒結果就當作過期。
    private static let approvalPollLimit = 330

    /// 等這把權杖被核准。核准回 `true`;被取消或使用者換了流程回 `false`(不改畫面);拒絕、過期、權杖失效丟 `DeviceApprovalFlowError`。
    /// 查詢暫時失敗(連不上、限流)不當成結果,繼續等。顯示的驗證碼從頭到尾是自己算的那一個,主機查詢時給的一律不看。
    private func awaitApproval(address: HostServiceAddress, deviceToken: String, code: String?, attempt current: Int) async throws -> Bool {
        phase = .awaitingApproval(code: code)
        for _ in 0..<Self.approvalPollLimit {
            do { try await sleep(Self.approvalPollInterval) } catch { return false }
            guard !Task.isCancelled, current == attempt else { return false }
            let status: DeviceApproval
            do {
                status = try await hostService.pairing.approvalStatus(address: address, deviceToken: deviceToken, traffic: recorder)
            } catch {
                guard current == attempt else { return false }
                if (error as? HostServiceError)?.requiresPairing == true {
                    pairing?.isVoided = true
                    throw DeviceApprovalFlowError.revoked
                }
                continue
            }
            guard current == attempt else { return false }
            switch status {
            case .approved:
                if var pairing { pairing.device.approval = .approved; self.pairing = pairing }
                return true
            case .denied:
                pairing?.isVoided = true
                throw DeviceApprovalFlowError.denied
            case .expired:
                pairing?.isVoided = true
                throw DeviceApprovalFlowError.expired
            case .pending(_, _, let newID):
                if let newID {
                    approvalID = newID
                    approvalIDs.insert(newID)
                }
            }
        }
        discardPendingPairing()
        throw DeviceApprovalFlowError.expired
    }

    /// 配對拿到的權杖沒存下來(取消、離開流程):請主機撤銷，主機不留沒用的權杖。
    package func discardUnsavedPairing() {
        guard let pairing, !pairing.isSaved else { return }
        self.pairing = nil
        retire(pairing)
    }

    /// 放棄還沒核准的配對:請主機立刻作廢。已核准的留著,再測試時沿用。
    private func discardPendingPairing() {
        guard let pairing, pairing.device.approval != .approved else { return }
        discardUnsavedPairing()
    }

    /// 還在等核准的權杖撤銷失敗也不提示:主機到期會自己作廢。主機已作廢(拒絕、過期、撤銷)的不必再送。
    private func retire(_ pairing: Pairing) {
        guard !pairing.isVoided, !pairing.device.approval.isClosedWithoutApproval else { return }
        connectionCredentials.retire(
            .discarded(
                token: pairing.device.deviceToken, slot: ConnectionSlot(host: hostID, connection: entryID), via: .https(pairing.address),
                attachments: .none, isPendingApproval: pairing.device.approval != .approved, reason: .unsavedPairing))
    }

    /// 取消進行中的測試;還沒核准的配對一併作廢。
    package func cancelTest() {
        attempt += 1
        discardPendingPairing()
        phase = .editing
    }

    /// 目前停在主機身分確認(或指紋變了)時，出示的那一把 key。
    package var presentedHostKey: HostKeyFingerprint? {
        switch phase {
        case .confirmHostKey(let fingerprint), .hostKeyChanged(let fingerprint, _): fingerprint
        default: nil
        }
    }

    /// 目前停在 TLS 指紋確認時,主機出示的那把指紋。
    package var presentedTLSFingerprint: TLSKeyFingerprint? {
        if case .confirmTLSFingerprint(let fingerprint) = phase { fingerprint } else { nil }
    }

    /// 確認主機剛剛出示的 TLS 指紋,記在這次流程裡(呼叫端接著重新測試,之後配對與連線都釘它)。沒有待確認的指紋或不是 HTTPS 時回 `false`。
    @discardableResult
    package func trustPresentedTLSFingerprint(for draft: HostConnectionDraft) -> Bool {
        guard case .https(let address, _) = draft.connection, case .confirmTLSFingerprint(let presented) = phase else { return false }
        acceptedTLSPin = (address, presented)
        return true
    }

    /// 不信任主機出示的 TLS 指紋:回到編輯,不配對、不儲存。
    package func declinePresentedTLSFingerprint() {
        guard case .confirmTLSFingerprint = phase else { return }
        acceptedTLSPin = nil
        cancelTest()
    }

    /// 信任主機剛剛出示的那一把 key,記在這次流程裡(呼叫端接著重新測試)。
    /// 只有第一次連線(`confirmHostKey`)能信任;指紋變了(`hostKeyChanged`)一律不行、不能一鍵略過。
    /// 永遠不清空 pin 然後信任下一個回應者(行為規格 §8.2)。沒有待確認的 key 或不是 SSH 時回 `false`。
    @discardableResult
    package func trustPresentedHostKey(for draft: HostConnectionDraft) -> Bool {
        guard case .ssh(let ssh) = draft.connection, case .confirmHostKey(let presented) = phase else { return false }
        accepted = (presented, ssh.settings.endpoint)
        return true
    }

    /// 使用者確認後在主機上更新 herdr(macOS／Linux 是 `herdr update --handoff`);回傳是否可以馬上重測。
    /// Windows 的伺服器不會交接到新版：先請使用者在主機上重啟伺服器，不馬上重測(重測只會再看到舊版)。
    package func updateHerdr(_ draft: HostConnectionDraft) async -> Bool {
        guard case .ssh(let ssh) = draft.connection, case .needsUpdate = phase else { return false }
        phase = .updating
        let channel = metered(makeChannel(ssh.settings.endpoint, ssh.settings.hostKeyPin, credential(for: ssh)))
        let outcome: HerdrUpdateOutcome
        do {
            outcome = try await HostProbe(channel: channel, herdr: ssh.settings.herdr).updateHerdr()
            await channel.disconnect()
        } catch {
            await channel.disconnect()
            fail(error, connection: ssh.method, authentication: ssh.authentication, host: ssh.settings.endpoint.host)
            return false
        }
        guard outcome == .handedOff else {
            phase = .restartServerRequired
            return false
        }
        return true
    }

    /// 組出要存的主機。已存的主機從它自己出發(保留其他組連線方式、順序、目前使用、備援設定、主機 ID 與只存在這支裝置的設定),
    /// 只換這次作用的那一組;新增一組附在最後、不改目前使用。新主機就是單一連線。
    private func composed(name: String, connection: HostConfiguration.Connection, operatingSystem: HostOperatingSystem?, identityPin: HostKeyFingerprint?) -> HostConfiguration {
        guard let existing else {
            return HostConfiguration(id: hostID, name: name, connection: connection, operatingSystem: operatingSystem, identityPin: identityPin)
        }
        var host = existing
        if let operatingSystem { host.operatingSystem = operatingSystem }
        // 先前連線(#1208)只記錄:換成這種連線方式了,同種類的那一筆已經用上,清掉避免堆疊。
        host.alternateConnections = existing.alternateConnections.filter { $0.method != connection.method }
        if isAdding {
            // 新增的一組帶著自己第一次看到的身分,不沿用別組的(J1)。
            host = host.addingConnection(connection, id: entryID, identityPin: identityPin)
        } else {
            host.name = name
            // 取代這一組(種類或端點不同)時,`replacingConnection` 自己清掉它的身分;這次連線測試有回報身分就記下。
            // 作用的那組換了位址:不再是同一台主機的證據,主機 ID 也作廢。
            let replaced = existing.replacing(entryID, with: connection)
            host = host.replacingConnection(entryID, with: connection)
            if let identityPin { host = host.settingIdentityPin(identityPin, for: entryID) }
            host = host.settingNeedsReconfirmation(false, for: entryID)
            if replaced, entryID == existing.currentConnectionID { host.hostServiceID = nil }
        }
        return host
    }

    /// 儲存。測試沒通過或之後改過欄位就不存;寫入失敗時留在流程並說明原因。
    ///
    /// 祕密先寫(寫不進 Keychain 就什麼都不存),再存主機設定;不再需要的祕密刪掉。
    package func save(_ draft: HostConnectionDraft?) -> HostConfiguration? {
        guard canSave(draft), let tested else { return nil }
        // 替換連線方式時舊組要用的祕密:先讀出來,後面可能刪掉共用的祕密。
        let oldSecret = isAdding ? nil : ((try? credentials.secrets.secret(for: hostID)) ?? nil)
        if case .https(let typedAddress, let pairingCode) = tested.draft.connection {
            let address = pinningAcceptedTLS(typedAddress)
            // 新增一組:位址跟這台主機現有的 HTTPS 連線重複就擋下(兩組一樣的連線沒有意義)。
            if isAdding, existing?.connections.contains(where: { $0.connection.hostService == address }) == true {
                fail(String(localized: "This host already has a connection method with this address."), error: DuplicateConnectionAddress())
                return nil
            }
            // 測試連線沒回報身分(連線沒有釘選機制)時保留已存且仍有效的 pin;有回報才更新。
            let host = composed(
                name: tested.draft.name, connection: .https(address), operatingSystem: nil,
                identityPin: testedIdentity ?? identityPin(for: address))
            return saveHostService(host, pairingCode: pairingCode, oldSecret: oldSecret)
        }
        guard case .ssh(let ssh) = tested.draft.connection else { return nil }
        let host = composed(name: tested.draft.name, connection: ssh.connection, operatingSystem: tested.operatingSystem, identityPin: nil)
        let wroteSecret: Bool
        do {
            if let secret = ssh.secret {
                try credentials.secrets.setSecret(secret, for: host.id)
                wroteSecret = true
            } else {
                // 祕密是整台主機一份:另一組 OpenSSH 還在時不能刪(#1269)。
                if existing != nil, !isAdding, ssh.authentication == nil || ssh.authentication == .deviceKey, !otherEntryUsesSecret(in: host) {
                    try credentials.secrets.setSecret(nil, for: host.id)
                }
                wroteSecret = false
            }
        } catch {
            fail(String(localized: "Couldn’t save this host’s sign-in details on this device."), error: error)
            return nil
        }
        do {
            try store.save(host)
            retireReplacedConnection(afterSavingAs: host, oldSecret: oldSecret)
            return host
        } catch {
            // 新主機沒存成：不要留下沒有主機的祕密。
            if wroteSecret, existing == nil { try? credentials.secrets.setSecret(nil, for: host.id) }
            fail(String(localized: "Couldn’t save this host on this device."), error: error)
            return nil
        }
    }

    /// HTTPS 主機：新配對的權杖先寫(寫不進 Keychain 就什麼都不存),再存主機設定;SSH 的祕密不再需要，刪掉。
    /// 先存新的、再撤舊的由 `ConnectionCredentials.install` 的簽章強制:存檔失敗權杖還原、什麼都不撤銷。
    private func saveHostService(_ host: HostConfiguration, pairingCode: String?, oldSecret: HostSecret?) -> HostConfiguration? {
        let newToken = pairingCode == nil ? nil : pairing?.device.deviceToken
        let slot = ConnectionSlot(host: host.id, connection: entryID)
        do {
            // 先前的 OpenSSH 連線還記著(#1208)時,它的密碼或私鑰留著,改回去才不必重新輸入。
            // 祕密是整台主機一份:另一組 OpenSSH 還在時不能刪(#1269)。
            if existing != nil, !isAdding, existing?.previousConnection(.openSSH) == nil, !otherEntryUsesSecret(in: host) {
                try credentials.secrets.setSecret(nil, for: host.id)
            }
        } catch {
            fail(String(localized: "Couldn’t save this host’s pairing on this device."), error: error)
            return nil
        }
        do {
            if let newToken, let address = host.connections.first(where: { $0.id == entryID })?.connection.hostService {
                try writeToken(newToken, address: address, slot: slot, host: host, oldSecret: oldSecret)
                pairing?.isSaved = true
            } else {
                try store.save(host)
            }
        } catch {
            fail(String(localized: "Couldn’t save this host on this device."), error: error)
            return nil
        }
        return host
    }

    /// 新權杖寫入並存主機;換掉的舊權杖(含 SSH 橋接或中繼組改成 HTTPS)經這組原本的連線退役。
    private func writeToken(
        _ token: String, address: HostServiceAddress, slot: ConnectionSlot, host: HostConfiguration, oldSecret: HostSecret?
    ) throws {
        try connectionCredentials.install(
            IssuedCredential(deviceToken: token, identityPin: host.identityPin(of: slot.connection)), at: ConnectionRef(slot: slot, method: .https), in: host,
            retiringVia: existingEntry?.connection, secret: oldSecret, isUnconfirmed: existing?.needsReconfirmation(of: entryID) ?? false,
            reason: .repaired
        ) {
            try store.save(host)
        }
    }

    /// 編輯時換掉了那組連線方式(種類或位址不同,例如 HTTPS 改 SSH、SSH 改 HTTPS 或換了 SSH 主機):
    /// 它在這組 Keychain 鍵上的裝置權杖不再有用,交給 `ConnectionCredentials` 退役(位址可信時請主機撤銷)。
    private struct DuplicateConnectionAddress: Error {}

    private func retireReplacedConnection(afterSavingAs host: HostConfiguration, oldSecret: HostSecret?) {
        guard !isAdding, let existing, let entry = existingEntry,
            let new = host.connections.first(where: { $0.id == entryID })?.connection
        else { return }
        connectionCredentials.retire(
            .replaced(
                slot: ConnectionSlot(host: existing.id, connection: entryID), from: entry.connection, to: new, secret: oldSecret, in: existing))
    }

    /// 存檔後的主機裡,作用那組以外還有沒有 OpenSSH 的連線(它的密碼或私鑰存在主機共用的那份祕密裡)。
    private func otherEntryUsesSecret(in host: HostConfiguration) -> Bool {
        host.connections.contains { $0.id != entryID && $0.connection.method == .openSSH }
    }

    // MARK: - 內部

    /// 開通道用的憑證來源(給需要自己開通道的流程，例如加入公鑰)。
    package func openChannel(for ssh: SSHConnectionDraft, credential: @escaping SSHCredentialProvider) -> any HostChannel {
        metered(makeChannel(ssh.settings.endpoint, ssh.settings.hostKeyPin, credential))
    }

    private func credential(for ssh: SSHConnectionDraft) -> SSHCredentialProvider {
        credentials.provider(
            method: ssh.method, authentication: ssh.authentication, hostID: ssh.secret == nil ? existing?.id : nil, entered: ssh.secret)
    }

    /// 只有主機或埠改變(或新主機)才重設 pin;改名稱、使用者、herdr 設定不重設(行為規格 §8.2)。
    package func pin(for endpoint: SSHEndpoint) -> HostKeyFingerprint? {
        if let accepted, Self.sameMachine(accepted.endpoint, endpoint) { return accepted.fingerprint }
        if let existing {
            // 已存的(位址已確認的)連線,或改用中繼前記下的先前連線(#1208)。
            let saved = existing.connections.filter { !$0.needsReconfirmation }.map(\.connection.ssh)
                + (existing.needsReconfirmation ? [] : existing.alternateConnections.map(\.ssh))
            if let match = saved.compactMap({ $0 }).first(where: { Self.sameMachine($0.endpoint, endpoint) }) { return match.hostKeyPin }
        }
        return nil
    }

    private static func sameMachine(_ lhs: SSHEndpoint, _ rhs: SSHEndpoint) -> Bool {
        lhs.host == rhs.host && lhs.port == rhs.port
    }

    /// 這次流程中以配對碼換得的權杖。
    private struct Pairing {
        var address: HostServiceAddress
        var code: String
        var device: PairedDevice
        /// 主機收下揭露的亂數了:可以顯示驗證碼、再測試時沿用。
        var isRevealed = false
        /// 主機已作廢這把權杖。
        var isVoided = false
        /// 已存成主機的權杖(不再撤銷)。
        var isSaved = false
    }

    /// 連線測試用的權杖;用存著的權杖時不知道是否唯讀(`nil`)。
    private struct TestToken {
        var deviceToken: String
        var readOnly: Bool?
        var approval: DeviceApproval = .approved
    }
}

/// `withTestDeadline` 裡先到的一方決定結果，另一方取消。
private final class TestDeadlineRace<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, any Error>?
    private var pending: Result<Value, any Error>?
    private var tasks: [Task<Void, Never>] = []
    private var done = false

    func start(_ continuation: CheckedContinuation<Value, any Error>) {
        lock.lock()
        self.continuation = continuation
        let early = pending
        lock.unlock()
        if let early { finish(early) }
    }

    func track(_ task: Task<Void, Never>) {
        lock.lock()
        let finished = done
        if !finished { tasks.append(task) }
        lock.unlock()
        if finished { task.cancel() }
    }

    func finish(_ result: Result<Value, any Error>) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        guard let continuation else { pending = result; lock.unlock(); return }
        done = true
        let toCancel = tasks
        self.continuation = nil
        lock.unlock()
        toCancel.forEach { $0.cancel() }
        continuation.resume(with: result)
    }
}

/// 新裝置沒有被核准的結果(#904):權杖已失效,要拿新的配對碼重來。
package enum DeviceApprovalFlowError: Error, Equatable {
    case denied
    case expired
    /// 等待期間權杖被主機撤銷或不認得。
    case revoked

    /// 給使用者看的一句話與下一步。
    package var message: String {
        switch self {
        case .denied: String(localized: "The other device said no, so this one wasn’t added. Get a new pairing code to try again.")
        case .expired: String(localized: "No one said yes in time, so this device wasn’t added. Get a new pairing code to try again.")
        case .revoked: String(localized: "This device was removed from that host. Get a new pairing code to try again.")
        }
    }
}

/// 連線的持有期:最後一個持有者放掉時收尾一次。
final class HerdrUpdateLease: Sendable {
    private let onEnd: @Sendable () -> Void
    init(onEnd: @escaping @Sendable () -> Void) { self.onEnd = onEnd }
    deinit { onEnd() }
}
