import Foundation
import Observation
import PurrdrCore
import PurrdrHTTPS
import Synchronization

/// 純中繼配對的畫面 model(#1045、#1046、purrdr.host ADR-0030、ADR-0032):掃到帶中繼欄位的 QR 後,只靠中繼完成配對,
/// 不需要登入或 Cloudflare 權杖。
///
/// 只管狀態與文案:連線與握手在 `RelayPairingClient`(PurrdrHTTPS),這裡吃它的狀態串流,依狀態自動前進(不需手動重新整理)。
/// 核准後把裝置權杖、這台裝置的 app 金鑰與中繼主機一起存下(`saveHost`),之後走一般流程連線。
/// 第一台裝置由主機終端機核准:手機顯示驗證碼,使用者在終端機輸入。
/// 條件不符(手動輸入短碼、QR 沒有中繼欄位、主機沒有純中繼配對能力)時不送配對請求,直接引導改用 HTTPS 或 SSH(#1046)。
@MainActor
@Observable
public final class RelayPairingModel {
    public enum Phase: Equatable, Sendable {
        /// 還沒掃 QR code。
        case idle
        /// 連線與握手中,還沒有驗證碼。
        case connecting
        /// 等已核准的裝置核准;`expiresAt` 是主機給的到期時間(讀不懂時 `nil`,只顯示等待)。
        case pending(verificationCode: String, expiresAt: Date?)
        case approved
        /// 重新配對時掃到的主機公鑰與這組原本釘住的不同(主機可能重裝過):停下來等使用者確認是不是同一台,確認前不連線。
        case confirmingIdentityChange
        case problem(RelayPairingProblem)
    }

    /// 開始配對:依 QR 與裝置名稱取得狀態串流;握手通過時呼叫第三個參數交出主機公鑰(正式是 `RelayPairingClient.pair`)。
    public typealias Pair = @MainActor (
        _ invitation: RelayPairingInvitation, _ deviceName: String, _ onHostPublicKey: @escaping @Sendable (Data) -> Void
    ) -> AsyncThrowingStream<RelayPairingStatus, any Error>

    /// 存下核准後的中繼主機、它的裝置權杖與這台裝置的 app 金鑰(金鑰與權杖先寫,存不進去就整個失敗)。
    public typealias SaveHost = @MainActor (_ host: HostConfiguration, _ deviceToken: String, _ appKey: String) throws -> Void

    public private(set) var phase: Phase = .idle
    /// 剩餘秒數(只在 `pending` 且有到期時間時有值),由 `runCountdown()` 更新。
    public private(set) var remainingSeconds: Int?
    /// 核准並存好的主機。
    public private(set) var savedHost: HostConfiguration?

    @ObservationIgnored private let pair: Pair
    @ObservationIgnored private let saveHost: SaveHost
    @ObservationIgnored private let deviceName: String
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let sleep: Sleep
    @ObservationIgnored private var task: Task<Void, Never>?
    /// 這次配對的主機名稱;沒給用 QR 的位址或「Host」。
    @ObservationIgnored private var hostNameOverride: String?
    /// 這次預期的房間 id(設定碼引導產生的):QR 不是它(別台主機)就中止、不送配對請求。
    @ObservationIgnored private var expectedRoomID: String?
    /// 重新配對或換中繼服務(#1375):握手拿到的主機公鑰必須等於這組原本釘住的(小寫十六進位),否則是另一台主機。
    @ObservationIgnored private var requiredHostPublicKey: String?
    /// 公鑰不符時是請使用者確認(重新配對),還是直接當成別台主機擋下(換中繼服務以外的情況)。
    @ObservationIgnored private var allowsIdentityChange = false
    /// 使用者已確認「是同一台」:這次配對不再比對釘住的公鑰,存檔時要帶著它(`applyRelayPairing(acceptingIdentityChange:)`)。每次重新掃描都歸零。
    public private(set) var identityChangeAccepted = false
    /// 等使用者確認時暫存的邀請;確認後才用它連線。
    @ObservationIgnored private var invitationAwaitingIdentityConfirmation: RelayPairingInvitation?
    /// 核准後才發現不是同一台主機(備援):剛拿到、不會存下的裝置權杖要撤銷再丟棄。參數:這次的中繼位址、權杖、這次的 app 金鑰。
    @ObservationIgnored public var unwantedTokenDiscarder: (@MainActor (RelayAddress, String, String) -> Void)?
    /// 這次是更新既有那組中繼連線(重新配對、換中繼服務),不是新增:完成文字不同。
    @ObservationIgnored public var updatesExistingConnection = false
    /// 核准並存好之後的完成說明。
    public var completionMessage: String {
        let name = savedHost?.name ?? ""
        return updatesExistingConnection
            ? String(localized: "Updated the relay connection for \(name).") : String(localized: "\(name) was added.")
    }
    /// 存好之後交給畫面的主機;併進既有主機時換成既有那台(id 與名稱),不然畫面拿到的是暫時的新 UUID。
    @ObservationIgnored public var savedHostResolver: (@MainActor (HostConfiguration) -> HostConfiguration)?

    public init(
        deviceName: String, pair: @escaping Pair, saveHost: @escaping SaveHost,
        now: @escaping @Sendable () -> Date = { Date() }, sleep: @escaping Sleep = Sleeping.task
    ) {
        self.deviceName = deviceName
        self.pair = pair
        self.saveHost = saveHost
        self.now = now
        self.sleep = sleep
    }

    /// 正在等已核准的裝置核准(倒數只在這時跑)。
    public var isWaitingForApproval: Bool {
        if case .pending = phase { return true }
        return false
    }

    /// 設定碼引導交來的條件(只影響之後的配對):主機名稱、預期的房間 id。沒給就是掃到什麼配什麼。
    public func expect(roomID: String?, hostName: String?) {
        expectedRoomID = roomID
        hostNameOverride = hostName
    }

    /// 要求主機公鑰(十六進位,不分大小寫)相同:掃到別台主機的 QR 在核准前就中止。與 `expect` 分開,不被它覆蓋。
    /// `allowingIdentityChange`:不符時改為請使用者確認(`confirmingIdentityChange`),不直接擋下。
    public func requireHostPublicKey(_ hex: String?, allowingIdentityChange: Bool = false) {
        requiredHostPublicKey = hex
        allowsIdentityChange = allowingIdentityChange
    }

    /// 使用者確認「是同一台」:這一次配對改以新的主機身分完成。同步呼叫(不經 Task,#1002)。
    public func acceptIdentityChange() {
        guard phase == .confirmingIdentityChange, let invitation = invitationAwaitingIdentityConfirmation else { return }
        invitationAwaitingIdentityConfirmation = nil
        identityChangeAccepted = true
        begin(invitation)
    }

    /// 使用者取消:什麼都不寫,回到掃描前。
    public func declineIdentityChange() {
        reset()
    }

    // MARK: - 入口

    /// 掃到(或貼上)的內容:不是配對連結回 `false`(掃描器繼續掃);是就開始配對。
    @discardableResult
    public func scan(_ text: String) -> Bool {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let invitation = RelayPairingInvitation(link: url)
        else { return false }
        identityChangeAccepted = false
        begin(invitation)
        return true
    }

    /// 開始配對(同一時間只有一個)。
    public func begin(_ invitation: RelayPairingInvitation) {
        task?.cancel()
        // 先進連線中,畫面不會閃過「掃描」那一頁。
        if invitation.relay != nil { phase = .connecting }
        task = Task { await run(invitation) }
    }

    /// 回到掃描前(「再掃一次」)。
    public func reset() {
        cancel()
        remainingSeconds = nil
        identityChangeAccepted = false
        invitationAwaitingIdentityConfirmation = nil
        phase = .idle
    }

    /// 離開畫面:放掉串流,連線會主動關閉,中繼才會釋放名額。
    public func cancel() {
        task?.cancel()
        task = nil
    }

    /// 等目前這次配對結束(測試用)。
    package func settled() async {
        await task?.value
    }

    // MARK: - 流程

    /// 跑完一次配對。
    public func run(_ invitation: RelayPairingInvitation) async {
        guard let relay = invitation.relay else {
            phase = .problem(.qrLacksRelay)
            return
        }
        if let expectedRoomID, relay.keyHash != expectedRoomID {
            phase = .problem(.wrongHost)
            return
        }
        // 掃描當下就比對:QR 的主機指紋不是釘住公鑰的指紋,就是另一台主機,不連線、不送核准請求。
        if !identityChangeAccepted, let required = requiredHostPublicKey, let pinned = HostIdentityVerifier.bytes(hex: required),
           RelayPairingInvitation.fingerprint(ofHostPublicKey: pinned) != relay.hostFingerprint.lowercased()
        {
            if allowsIdentityChange {
                invitationAwaitingIdentityConfirmation = invitation
                phase = .confirmingIdentityChange
            } else {
                phase = .problem(.differentHost)
            }
            return
        }
        savedHost = nil
        remainingSeconds = nil
        phase = .connecting
        let hostKey = HostKeyBox()
        let stream = pair(invitation, deviceName) { key in hostKey.set(key) }
        do {
            for try await status in stream {
                if Task.isCancelled { return }
                if handle(status, invitation: invitation, relay: relay, hostKey: hostKey.value) { return }
            }
            if Task.isCancelled { return }
            // 串流在結束狀態之前就結束了。
            phase = .problem(.connectionLost)
        } catch {
            if Task.isCancelled || error is CancellationError { return }
            phase = .problem(RelayPairingProblem(error: error))
        }
    }

    /// 處理一則狀態;回 `true` 表示這是結束狀態。
    private func handle(
        _ status: RelayPairingStatus, invitation: RelayPairingInvitation, relay: RelayPairingInvitation.Relay, hostKey: Data?
    ) -> Bool {
        if case .pending = status, isDifferentHost(hostKey) {
            phase = .problem(.differentHost)
            return true
        }
        if case .approved(let token, let appKey) = status, isDifferentHost(hostKey) {
            // 備援:核准時才發現。剛拿到的權杖不會存,不等待地請那台主機撤銷。
            if let token, !token.isEmpty, let appKey, !appKey.isEmpty, let hostKey,
               let address = RelayAddress(keyHash: relay.keyHash, hostPublicKey: hostKey.lowercaseHex, relayURL: relay.serviceURL)
            {
                unwantedTokenDiscarder?(address, token, appKey)
            }
            phase = .problem(.differentHost)
            return true
        }
        switch status {
        case .pending(let code, let expiresAt):
            let expires = Self.date(fromRFC3339: expiresAt)
            phase = .pending(verificationCode: code, expiresAt: expires)
            remainingSeconds = expires.map { Self.secondsLeft(until: $0, now: now()) }
            return false
        case .approved(let token, let appKey):
            finishApproved(token: token, appKey: appKey, invitation: invitation, relay: relay, hostKey: hostKey)
            return true
        case .denied:
            phase = .problem(.denied)
            return true
        case .expired:
            phase = .problem(.expired)
            return true
        case .failed(let reason, let retryAfterMs):
            phase = .problem(RelayPairingProblem(failure: reason, retryAfterMs: retryAfterMs))
            return true
        }
    }

    private func isDifferentHost(_ hostKey: Data?) -> Bool {
        guard !identityChangeAccepted, let requiredHostPublicKey, let hostKey else { return false }
        return ConnectionIdentity.relayPublicKey(hostKey.lowercaseHex) != .relayPublicKey(requiredHostPublicKey)
    }

    private func finishApproved(
        token: String?, appKey: String?, invitation: RelayPairingInvitation, relay: RelayPairingInvitation.Relay, hostKey: Data?
    ) {
        remainingSeconds = nil
        guard let token, !token.isEmpty, let appKey, !appKey.isEmpty else {
            phase = .problem(.approvalIncomplete)
            return
        }
        guard let hostKey,
              let address = RelayAddress(keyHash: relay.keyHash, hostPublicKey: hostKey.lowercaseHex, relayURL: relay.serviceURL)
        else {
            phase = .problem(.somethingWentWrong)
            return
        }
        let host = HostConfiguration(name: hostNameOverride ?? Self.hostName(for: invitation), connection: .relay(address))
        do {
            try saveHost(host, token, appKey)
            savedHost = savedHostResolver?(host) ?? host
            phase = .approved
        } catch RelayHostSupportError.differentHost {
            // 存檔時才發現不是同一台主機:不是存檔失敗;剛拿到的權杖撤銷後丟棄。
            unwantedTokenDiscarder?(address, token, appKey)
            phase = .problem(.differentHost)
        } catch {
            phase = .problem(.saveFailed)
        }
    }

    // MARK: - 倒數

    /// 每秒更新剩餘秒數,直到不再等核准。**只在畫面可見且 app 在前景時呼叫**(進背景不推進、不寫狀態);
    /// 到期時間到了不自己判失敗,等主機的 `expired` 狀態。
    public func runCountdown() async {
        while case .pending(_, let expiresAt?) = phase {
            remainingSeconds = Self.secondsLeft(until: expiresAt, now: now())
            do { try await sleep(.seconds(1)) } catch { return }
        }
    }

    static func secondsLeft(until date: Date, now: Date) -> Int {
        max(0, Int(date.timeIntervalSince(now).rounded(.up)))
    }

    /// 「m:ss」。
    public static func clockText(seconds: Int) -> String {
        let clamped = max(0, seconds)
        return "\(clamped / 60):\(String(format: "%02d", clamped % 60))"
    }

    static func date(fromRFC3339 text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    private static func hostName(for invitation: RelayPairingInvitation) -> String {
        HostServiceAddress(invitation.address)?.hostName ?? String(localized: "Host")
    }

    /// 握手在背景執行緒交出主機公鑰,核准時在主執行緒讀。
    private final class HostKeyBox: Sendable {
        private let storage = Mutex<Data?>(nil)
        var value: Data? { storage.withLock { $0 } }
        func set(_ key: Data) { storage.withLock { $0 = key } }
    }
}
