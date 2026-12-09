import Foundation
import Observation
import PurrdrCore
import PurrdrHTTPS

/// 啟用已存主機的中繼模式沒成功時,要對使用者說的話(#1045):一則標題加一到兩步,不寫技術名詞。
public enum RelayActivationProblem: Equatable, Sendable {
    /// 操作記錄用的錯誤碼(只有案例名)。
    var recordCode: String {
        String(String(describing: self).prefix { $0 != "(" })
    }

    case notEnabled
    case signedOut
    case readOnlyDevice
    case hostNeedsUpdate
    case hostNeedsPairing
    case hostOffline
    case notReady
    case saveFailed
    /// 登記好了,但經中繼連不上這台主機(連線測試沒過);原本的連線設定沒動。
    case relayUnreachable
    case somethingWentWrong

    public init(error: any Error) {
        if let error = error as? RelayEnrollmentError, error == .hostLacksRelay {
            self = .hostNeedsUpdate
        } else if let error = error as? RelayConnectionError {
            self = error == .notEnabled ? .notEnabled : .somethingWentWrong
        } else if let error = error as? HostServiceError {
            self = Self.problem(for: error)
        } else if let error = error as? BackendError {
            self = Self.problem(for: error)
        } else if let error = error as? RelayEndpointError, error == .notProvisioned {
            self = .notReady
        } else {
            self = .somethingWentWrong
        }
    }

    private static func problem(for error: HostServiceError) -> RelayActivationProblem {
        if error.requiresPairing { return .hostNeedsPairing }
        switch error {
        case .readOnlyDevice: return .readOnlyDevice
        case .hostServiceUpdateRequired, .unsupported: return .hostNeedsUpdate
        case .unreachable, .hostNotFound, .notOnTailnet, .connectionLost, .hostServiceNotRunning: return .hostOffline
        default: return .somethingWentWrong
        }
    }

    private static func problem(for error: BackendError) -> RelayActivationProblem {
        switch error {
        case .signedOut: return .signedOut
        case .backend(_, let code, _): return code == "relay_not_enabled" ? .notEnabled : .somethingWentWrong
        case .unreachable: return .notReady
        default: return .somethingWentWrong
        }
    }

    public var headline: String {
        switch self {
        case .notEnabled: return String(localized: "Relay Mode isn’t turned on for your account")
        case .signedOut: return String(localized: "Sign in to Purrdr first")
        case .readOnlyDevice: return String(localized: "This device can only look")
        case .hostNeedsUpdate: return String(localized: "The host needs an update first")
        case .hostNeedsPairing: return String(localized: "Pair this device with the host first")
        case .hostOffline: return String(localized: "Couldn’t reach the host")
        case .notReady: return String(localized: "Relay Mode isn’t ready yet")
        case .saveFailed: return String(localized: "Couldn’t save this change on this device")
        case .relayUnreachable: return String(localized: "Couldn’t connect through Relay Mode")
        case .somethingWentWrong: return String(localized: "Something went wrong")
        }
    }

    public var steps: [String] {
        switch self {
        case .notEnabled:
            return [String(localized: "Keep using your current connection.")]
        case .signedOut:
            return [String(localized: "Open Settings, sign in to your account, then try again.")]
        case .readOnlyDevice:
            return [String(localized: "This device can’t change the host. Ask someone with full access to turn on Relay Mode.")]
        case .hostNeedsUpdate:
            return [String(localized: "Update the Purrdr host service on the host, then try again.")]
        case .hostNeedsPairing:
            return [String(localized: "Pair this device with the host again, then try again.")]
        case .hostOffline:
            return [
                String(localized: "Make sure the host is awake and connected to the internet."),
                String(localized: "Then try again."),
            ]
        case .notReady:
            return [String(localized: "Please try again later.")]
        case .saveFailed:
            return [String(localized: "Try again.")]
        case .relayUnreachable:
            return [
                String(localized: "Your current connection is unchanged."),
                String(localized: "Make sure the host is awake and connected to the internet, then try again."),
            ]
        case .somethingWentWrong:
            return [String(localized: "Try again."), String(localized: "If it keeps failing, update Purrdr and the host service.")]
        }
    }

    /// 再按一次有機會成功。
    public var canRetry: Bool {
        switch self {
        case .notEnabled, .signedOut, .readOnlyDevice, .hostNeedsUpdate, .hostNeedsPairing: return false
        case .hostOffline, .notReady, .saveFailed, .relayUnreachable, .somethingWentWrong: return true
        }
    }
}

/// 連線測試遇到「主機還沒連上中繼」時的重試規則(#1195):主機服務在 `relay.install` 回應後還要約 1～2 秒才連上中繼,
/// app 太早連進去(實測連入後約 300ms 就收到「主機不在線」),這是暫時的,所以在有上限的時間內間隔重試。
/// 確定性的失敗(裝置已滿、額度用完、沒開通、配對失效、握手失敗、要更新)重試也不會好,第一次就停。
struct RelayVerifyRetryPolicy: Equatable, Sendable {
    /// 兩次嘗試之間的間隔。
    var interval: Duration = .milliseconds(1500)
    /// 等待時間的總上限(不含每次嘗試本身的時間;整體仍受連線測試期限約束)。
    var totalWait: Duration = .seconds(20)

    /// 只有「主機不在線」值得再試(中繼的 peerDown／dropped 在傳輸層都變成它)。
    static func isRetryable(_ error: any Error) -> Bool {
        (error as? HostServiceError) == .unreachable
    }

    /// 已經等了 `waited` 之後還要不要再等一個間隔。
    func allowsAnotherWait(after waited: Duration) -> Bool { waited + interval <= totalWait }
}

/// 已存主機改用中繼模式(#1045):選了 → 一頁白話說明 → 一個主要按鈕 → 進度 → 完成。
///
/// 只有已用 HTTPS 配對過、這支裝置有裝置權杖的主機能直接啟用:經那條既有連線請主機服務登錄中繼,
/// 登記後先以中繼位址連線測試,通過才把這台主機的連線方式換成中繼(沒有備援連線、不自動切換),裝置權杖沿用。
/// SSH 主機與沒配對過的主機沒有裝置權杖,改走「用中繼配對」(新增主機時掃 QR code)。
@MainActor
@Observable
public final class RelayActivationModel {
    public enum Availability: Equatable, Sendable {
        /// 這台主機已用 HTTPS 配對過:可以直接啟用。
        case canActivate
        /// 沒有裝置權杖(SSH 主機、沒配對過):改用「用中繼配對」新增。
        case needsRelayPairing
    }

    public enum Phase: Equatable, Sendable {
        /// 說明頁,按鈕可按。
        case explaining
        case working
        case done
        case problem(RelayActivationProblem)
    }

    public let availability: Availability
    public private(set) var phase: Phase = .explaining
    /// 啟用完成、已存下的主機(連線方式是中繼)。
    public private(set) var activatedHost: HostConfiguration?

    @ObservationIgnored private let host: HostConfiguration
    @ObservationIgnored private let isAvailable: @MainActor () -> Bool
    @ObservationIgnored private let isReadOnly: @MainActor () async -> Bool
    @ObservationIgnored private let enroll: @MainActor (_ name: String) async throws -> RelayAddress
    @ObservationIgnored private let verify: @MainActor (_ address: RelayAddress) async throws -> Void
    @ObservationIgnored private let save: @MainActor (_ host: HostConfiguration) throws -> Void
    @ObservationIgnored private let discard: @MainActor (_ address: RelayAddress) async -> Void
    @ObservationIgnored private let verifyDeadline: Duration
    @ObservationIgnored private let sleep: Sleep
    @ObservationIgnored private let retryPolicy = RelayVerifyRetryPolicy()
    @ObservationIgnored private let retrySleep: Sleep

    /// - Parameters:
    ///   - verifyDeadline: 連線測試的期限(#1116);到了視為連不上。
    ///   - sleep: 期限的計時(測試注入)。
    /// 連線測試的預設期限:涵蓋中繼握手逾時,再加一個標準指令期限給握手之後的那次讀取;
    /// 比握手逾時短的話,握手慢但會成功的連線會被誤判連不上(#1116)。
    public static let defaultVerifyDeadline: Duration = RelayHostServiceTransport.defaultHandshakeTimeout + HostCommandDeadline.standard

    public init(
        host: HostConfiguration, availability: Availability, isAvailable: @escaping @MainActor () -> Bool,
        isReadOnly: @escaping @MainActor () async -> Bool,
        enroll: @escaping @MainActor (_ name: String) async throws -> RelayAddress,
        verify: @escaping @MainActor (_ address: RelayAddress) async throws -> Void,
        save: @escaping @MainActor (_ host: HostConfiguration) throws -> Void,
        discard: @escaping @MainActor (_ address: RelayAddress) async -> Void,
        verifyDeadline: Duration = RelayActivationModel.defaultVerifyDeadline, sleep: @escaping Sleep = Sleeping.task,
        retrySleep: @escaping Sleep = Sleeping.task
    ) {
        self.retrySleep = retrySleep
        self.verifyDeadline = verifyDeadline
        self.sleep = sleep
        self.host = host
        self.availability = availability
        self.isAvailable = isAvailable
        self.isReadOnly = isReadOnly
        self.enroll = enroll
        self.verify = verify
        self.save = save
        self.discard = discard
    }

    /// 這個選項要不要顯示:只有開通中繼模式的會員看得到;已經是中繼主機的不需要再啟用。
    public var isOffered: Bool { isAvailable() && host.connectionMethod != .relay }

    /// 主要按鈕能不能按。
    public var canActivate: Bool {
        guard availability == .canActivate else { return false }
        switch phase {
        case .explaining: return true
        case .problem(let problem): return problem.canRetry
        case .working, .done: return false
        }
    }

    /// 說明頁出現時:唯讀裝置不能啟用,直接說明、停用按鈕。
    public func prepare() async {
        guard availability == .canActivate, phase == .explaining else { return }
        if await isReadOnly() { phase = .problem(.readOnlyDevice) }
    }

    /// 按下主要按鈕。`name` 是編輯頁目前的主機名稱(空白用原本的)。
    public func activate(name: String) async {
        guard canActivate else { return }
        guard isAvailable() else {
            phase = .problem(.notEnabled)
            return
        }
        phase = .working
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? host.name : trimmed
        let address: RelayAddress
        do {
            address = try await enroll(finalName)
        } catch {
            if Task.isCancelled || error is CancellationError {
                phase = .explaining
                return
            }
            phase = .problem(RelayActivationProblem(error: error))
            return
        }
        // 連線測試通過才存(#979):先經這個中繼位址實際連一次,連不上就撤掉剛登記的配對、原本的連線設定不動。
        // 連線測試有自己的期限(#1116):卡住不能讓使用者一直停在處理中,逾時當作連不上。
        // 主機剛登記完還要一下子才連上中繼(#1195):「主機不在線」在上限內間隔重試,其他失敗第一次就停。
        let verify = self.verify
        let policy = retryPolicy
        let retrySleep = self.retrySleep
        do {
            try await HostCommandDeadline.run(verifyDeadline, sleep: sleep) {
                var waited = Duration.zero
                while true {
                    do { return try await verify(address) } catch {
                        guard RelayVerifyRetryPolicy.isRetryable(error), policy.allowsAnotherWait(after: waited) else { throw error }
                        try await retrySleep(policy.interval)
                        waited += policy.interval
                    }
                }
            }
        } catch {
            // 撤銷不能跟著取消(#1116):已取消的 Task 裡底層請求會立刻被取消、後台配對殘留,所以放到不繼承取消的獨立 Task。
            await revoke(address)
            if Task.isCancelled || error is CancellationError {
                phase = .explaining
                return
            }
            phase = .problem(.relayUnreachable)
            return
        }
        var updated = host
        updated.name = finalName
        updated.connection = .relay(address)
        do {
            try save(updated)
        } catch {
            // 沒存成:不要在後台留著這組配對。
            await revoke(address)
            phase = .problem(.saveFailed)
            return
        }
        activatedHost = updated
        phase = .done
    }

    /// 撤銷剛登記的配對,在不繼承取消的獨立 Task 裡做完才返回。
    private func revoke(_ address: RelayAddress) async {
        let discard = self.discard
        await Task { @MainActor in await discard(address) }.value
    }
}
