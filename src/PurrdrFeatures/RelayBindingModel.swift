import Foundation
import Observation
import PurrdrCore

/// 首次綁定沒成功時要對使用者說的話:一則標題加一到兩步,不寫技術名詞。
public enum RelayBindingProblem: Equatable, Sendable {
    case tokenMissing
    case tokenRejected
    case tokenInactive
    case insufficientPermission
    case noAccount
    case unreachable
    /// Cloudflare 拒絕了部署(訊息只進記錄,不給使用者看)。
    case cloudflareRejected
    /// 中繼已部署,但記到 Purrdr 帳號失敗。
    case reportFailed
    case signedOut
    case saveFailed
    /// 這個版本的 app 沒有附上中繼程式。
    case unavailable
    case deviceNotReady
    /// 刪除 Cloudflare 上的 Worker 沒成功(解綁沒有進行)。
    case workerDeleteFailed
    /// Purrdr 帳號那邊解綁沒成功。
    case unbindFailed
    /// 讀不到 Purrdr 帳號記的中繼綁定,不能判斷是首次綁定還是換帳號,所以不部署。
    case bindingUnavailable
    case somethingWentWrong

    /// 操作記錄用的錯誤碼(只有案例名)。
    var recordCode: String { String(describing: self) }

    public var headline: String {
        switch self {
        case .tokenMissing: String(localized: "Paste your Cloudflare token first")
        case .tokenRejected: String(localized: "Cloudflare didn’t accept this token")
        case .tokenInactive: String(localized: "This token has expired or been turned off")
        case .insufficientPermission: String(localized: "This token can’t set up the relay")
        case .noAccount: String(localized: "This token can’t see a Cloudflare account")
        case .unreachable: String(localized: "Couldn’t reach Cloudflare")
        case .cloudflareRejected: String(localized: "Cloudflare couldn’t set up the relay")
        case .reportFailed: String(localized: "The relay is set up, but Purrdr couldn’t save it")
        case .signedOut: String(localized: "Sign in to Purrdr first")
        case .saveFailed: String(localized: "Couldn’t save the token on this device")
        case .unavailable: String(localized: "This version of Purrdr can’t set up the relay")
        case .deviceNotReady: String(localized: "This device isn’t ready yet")
        case .workerDeleteFailed: String(localized: "Couldn’t remove the relay from Cloudflare")
        case .unbindFailed: String(localized: "Couldn’t stop using this relay")
        case .bindingUnavailable: String(localized: "Couldn’t check the relay status")
        case .somethingWentWrong: String(localized: "Something went wrong")
        }
    }

    public var steps: [String] {
        switch self {
        case .tokenMissing:
            [String(localized: "Tap Create Token, then paste the token here.")]
        case .tokenRejected, .tokenInactive:
            [String(localized: "Tap Create Token to make a new one, then paste it here.")]
        case .insufficientPermission:
            [String(localized: "Tap Create Token: the permissions are already filled in."), String(localized: "Paste the new token here.")]
        case .noAccount:
            [String(localized: "Tap Create Token: the permissions are already filled in."), String(localized: "Paste the new token here.")]
        case .unreachable:
            [String(localized: "Check your internet connection, then try again.")]
        case .cloudflareRejected, .somethingWentWrong:
            [String(localized: "Try again."), String(localized: "If it keeps failing, update Purrdr.")]
        case .reportFailed:
            [String(localized: "Check your internet connection, then try again.")]
        case .signedOut:
            [String(localized: "Sign in to your account, then try again.")]
        case .saveFailed:
            [String(localized: "Try again.")]
        case .unavailable:
            [String(localized: "Update Purrdr from the App Store, then try again.")]
        case .deviceNotReady:
            [String(localized: "Unlock this device, then try again.")]
        case .workerDeleteFailed:
            [String(localized: "Try again, or turn off “Also remove the relay from Cloudflare” and stop using it anyway.")]
        case .unbindFailed, .bindingUnavailable:
            [String(localized: "Check your internet connection, then try again.")]
        }
    }

    /// 再按一次有機會成功。
    public var canRetry: Bool {
        switch self {
        case .tokenMissing, .tokenRejected, .tokenInactive, .insufficientPermission, .noAccount, .signedOut, .unavailable: false
        case .unreachable, .cloudflareRejected, .reportFailed, .saveFailed, .deviceNotReady, .workerDeleteFailed, .unbindFailed, .bindingUnavailable, .somethingWentWrong: true
        }
    }
}

/// 帳號頁的中繼區塊(purrdr.ios#1311、purrdr.server#ADR-0021):貼上 Cloudflare API 權杖 → 部署中繼到會員自己的帳號 → 回報後台。
///
/// 權杖只存這支裝置的 Keychain、**依會員區分**:`load(for:)` 換了會員就清掉畫面狀態並重讀,部署只用目前會員的權杖。
/// 沒有權杖的裝置也看得到後台記的中繼版本、權杖到期日與上次更新的裝置。
@MainActor
@Observable
public final class RelayBindingModel {
    public enum Phase: Equatable, Sendable {
        case idle
        case deploying(RelayDeployStep)
        /// 權杖看得到多個帳號,等使用者選(選好呼叫 `deploy(accountID:)`)。
        case chooseAccount([CloudflareAccount])
        /// 權杖屬於另一個 Cloudflare 帳號,等使用者確認(`confirmSwitch()`)或取消(`cancelSwitch()`)。
        case confirmSwitch(accountID: String)
        /// 已解綁;`workerDeleted` 表示一併刪掉了 Cloudflare 上的 Worker。
        case unbound(workerDeleted: Bool)
        case done(RelayDeployment.Outcome)
        case problem(RelayBindingProblem)
    }

    public private(set) var memberID: String?
    public private(set) var binding: RelayBinding?
    public private(set) var hasLoaded = false
    public private(set) var loadFailed = false
    public private(set) var hasStoredToken = false
    /// 上次更新中繼的裝置名稱(認不得時 `nil`)。
    public private(set) var updatedDeviceName: String?
    public private(set) var phase: Phase = .idle
    public var tokenInput = ""
    /// 這次換帳號時原本綁定的帳號 ID:畫面提示使用者自己去刪舊帳號的 Worker。
    public private(set) var switchedFromAccountID: String?
    /// 解綁時是否一併刪除 Worker(預設勾選;只在 `canOfferWorkerDeletion` 時有效)。
    public var deleteWorkerOnUnbind = true
    /// 回前景時發現後台已沒有綁定(別支手機解綁了),已自動刪掉這支手機的權杖。
    public private(set) var unboundElsewhere = false
    /// 領中繼憑證時後台標註需要更新(purrdr.server#100):綁定狀態還沒重讀到之前也先提示;更新成功或換會員就清掉。
    public private(set) var ticketReportedUpdateRequired = false

    /// 解綁成功後呼叫(清掉到期通知,#1313)。
    public var onUnbound: (@MainActor () async -> Void)?

    private let backend: any RelayBindingBackend
    private let tokens: any RelayTokenStore
    private let transport: any RelayDeployTransport
    private let artifact: RelayArtifact?
    private let backendURL: String
    private let deviceID: @MainActor () -> String?
    private let deviceName: @Sendable (String) async -> String?
    private let now: @MainActor () -> Date
    private var lastForegroundRead: Date?
    /// 每次部署開始加一:讀後台途中若部署過,讀到的「沒有綁定」可能是舊的,不能據此刪權杖。
    private var deployGeneration = 0

    /// 回前景重讀後台的最短間隔。
    public static let foregroundRefreshInterval: TimeInterval = 60

    /// - Parameter backendURL: 中繼抓憑證公鑰用的後台網址(結尾的 `/` 會去掉)。
    /// - Parameter deviceID: 這支裝置的後台裝置 id(推播裝置 id);讀不到時是 `nil`。
    /// - Parameter deviceName: 把後台的裝置 id 換成名稱(認不得是 `nil`)。
    public init(
        backend: any RelayBindingBackend, tokens: any RelayTokenStore, transport: any RelayDeployTransport, artifact: RelayArtifact?,
        backendURL: String, deviceID: @escaping @MainActor () -> String?, deviceName: @escaping @Sendable (String) async -> String? = { _ in nil },
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.now = now
        self.backend = backend
        self.tokens = tokens
        self.transport = transport
        self.artifact = artifact
        self.backendURL = backendURL.hasSuffix("/") ? String(backendURL.dropLast()) : backendURL
        self.deviceID = deviceID
        self.deviceName = deviceName
    }

    public var isDeploying: Bool {
        if case .deploying = phase { return true }
        return false
    }

    /// 有目前會員、不在部署中,而且有輸入或已存的權杖。
    public var canDeploy: Bool {
        memberID != nil && !isDeploying && (!trimmedInput.isEmpty || hasStoredToken)
    }

    /// 這支手機有權杖、而且該 Cloudflare 帳號沒有其他會員綁定時,解綁才能一併刪除 Worker。
    public var canOfferWorkerDeletion: Bool {
        guard let binding else { return false }
        return RelayUnbinder.canDeleteWorker(hasToken: hasStoredToken, binding: binding)
    }

    /// 需要更新、但這版 App 的打包中繼沒有比已部署的新:要先更新 App(有權杖且打包版較新時,回前景會自動更新,不算在內)。
    public var needsAppUpdate: Bool {
        guard let binding, binding.updateRequired || ticketReportedUpdateRequired else { return false }
        guard let artifact else { return true }
        return RelayUpdatePolicy.needsAppUpdate(bundledVersion: artifact.version, deployedVersion: binding.relayVersion, updateRequired: true)
    }

    private var trimmedInput: String { tokenInput.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 進帳號頁、下拉重新整理與會員改變時呼叫:換了會員(含登出)先清掉畫面狀態,再讀後台的綁定。
    public func load(for member: Member?) async {
        if member?.id != memberID {
            memberID = member?.id
            binding = nil
            hasLoaded = false
            loadFailed = false
            updatedDeviceName = nil
            phase = .idle
            tokenInput = ""
            switchedFromAccountID = nil
            unboundElsewhere = false
            ticketReportedUpdateRequired = false
            deleteWorkerOnUnbind = true
            lastForegroundRead = nil
        }
        guard let memberID else {
            hasStoredToken = false
            return
        }
        hasStoredToken = ((try? tokens.token(memberID: memberID)) ?? nil) != nil
        await reloadBinding(for: memberID)
    }

    /// 回前景時呼叫(不必先開帳號頁):中繼模式選項靠綁定狀態,所以這個會員還沒讀過、已綁定或這支手機有權杖時重讀(一分鐘內不重複);
    /// 讀過且沒綁定、也沒權杖就不讀。後台已沒有綁定就由 `load` 刪掉權杖並標記 `unboundElsewhere`。
    public func refreshOnForeground(for member: Member?) async {
        guard let member else { return }
        if memberID == member.id, hasLoaded,
           let lastForegroundRead, now().timeIntervalSince(lastForegroundRead) < Self.foregroundRefreshInterval { return }
        lastForegroundRead = now()
        await load(for: member)
        await updateIfBundleIsNewer()
    }

    /// 領中繼憑證時後台標註需要更新(`RelayTicketGrant.updateRequired`):記下來讓畫面提示,有權杖就趁機更新(沿用回前景的一分鐘間隔)。
    public func noteTicketUpdateRequired(for member: Member?) async {
        guard let member else { return }
        if member.id != memberID { await load(for: member) }
        ticketReportedUpdateRequired = true
        await refreshOnForeground(for: member)
    }

    /// 有權杖、沒有進行中或待使用者回答的操作、也沒有半途輸入的權杖,而且打包版比已部署的新才更新;從不往舊版或同版部署。
    private func updateIfBundleIsNewer() async {
        guard hasStoredToken, trimmedInput.isEmpty, let artifact, let deployed = binding?.relayVersion else { return }
        let mayRun: Bool = switch phase {
        case .idle, .done: true
        case .problem(let problem): problem.canRetry
        case .deploying, .chooseAccount, .confirmSwitch, .unbound: false
        }
        guard mayRun, RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: artifact.version, deployedVersion: deployed) else { return }
        await deploy(isAutomatic: true)
    }

    /// 提示已讀:收起「別支手機已解綁」的訊息。
    public func dismissUnboundElsewhere() { unboundElsewhere = false }

    /// 登出時刪掉該會員在這支手機的權杖(#1314)。
    public func forgetToken(memberID: String) {
        try? tokens.setToken(nil, memberID: memberID)
        if self.memberID == memberID { hasStoredToken = false }
    }

    /// 確認換帳號:用同一把權杖把中繼搬到新帳號。
    public func confirmSwitch() async {
        guard case .confirmSwitch(let accountID) = phase else { return }
        await deploy(accountID: accountID, confirmedSwitch: true)
    }

    /// 取消換帳號:什麼都沒寫,清掉輸入的權杖。
    public func cancelSwitch() {
        guard case .confirmSwitch = phase else { return }
        phase = .idle
        tokenInput = ""
    }

    /// 解綁:有權杖且勾選刪除、而且沒有其他會員綁定時先刪 Worker,再通知後台;成功後刪掉這支手機的權杖。不需要權杖。
    public func unbind() async {
        guard let memberID, !isDeploying, let currentBinding = binding else { return }
        let storedToken = (try? tokens.token(memberID: memberID)) ?? nil
        let unbinder = RelayUnbinder(transport: transport, backend: backend)
        do {
            let result = try await unbinder.unbind(
                binding: currentBinding, token: storedToken, deleteWorker: deleteWorkerOnUnbind)
            guard self.memberID == memberID else { return }
            try? tokens.setToken(nil, memberID: memberID)
            hasStoredToken = false
            binding = nil
            updatedDeviceName = nil
            tokenInput = ""
            switchedFromAccountID = nil
            phase = .unbound(workerDeleted: result.workerDeleted)
            await onUnbound?()
        } catch is CancellationError {
            return
        } catch let error as RelayDeploymentError {
            guard self.memberID == memberID else { return }
            phase = .problem(error == .unreachable ? .unreachable : .workerDeleteFailed)
        } catch {
            guard self.memberID == memberID else { return }
            if case BackendError.signedOut = error {
                phase = .problem(.signedOut)
            } else {
                phase = .problem(error is BackendError ? .unbindFailed : .somethingWentWrong)
            }
        }
    }

    /// - Parameter accountID: 權杖看得到多個帳號時使用者選的帳號。
    /// - Parameter confirmedSwitch: 使用者已確認換帳號(權杖屬於和目前綁定不同的帳號)。
    /// - Parameter isAutomatic: 回前景的自動更新(不是使用者明確操作):已部署版本不明時不部署。
    public func deploy(accountID: String? = nil, confirmedSwitch: Bool = false, isAutomatic: Bool = false) async {
        guard let memberID, !isDeploying else { return }
        guard let artifact else {
            phase = .problem(.unavailable)
            return
        }
        guard let deviceID = deviceID() else {
            phase = .problem(.deviceNotReady)
            return
        }
        if !hasLoaded || loadFailed {
            await reloadBinding(for: memberID)
            guard self.memberID == memberID else { return }
            if loadFailed {
                phase = .problem(.bindingUnavailable)
                return
            }
        }
        guard let token = currentToken(memberID: memberID) else {
            phase = .problem(.tokenMissing)
            return
        }
        phase = .deploying(.checkingToken)
        deployGeneration += 1
        unboundElsewhere = false
        switchedFromAccountID = nil
        let deployer = RelayDeployer(transport: transport, backend: backend, artifact: artifact, backendURL: backendURL, deviceID: deviceID)
        do {
            let deployment = try await deployer.deploy(
                token: token, accountID: accountID, bound: binding, confirmedSwitch: confirmedSwitch, isAutomatic: isAutomatic
            ) { [weak self] step in
                Task { @MainActor in self?.advance(to: step) }
            }
            guard self.memberID == memberID else { return }
            do {
                try tokens.setToken(token, memberID: memberID)
            } catch {
                phase = .problem(.saveFailed)
                return
            }
            hasStoredToken = true
            tokenInput = ""
            switchedFromAccountID = deployment.previousAccountID
            phase = .done(deployment.outcome)
            if deployment.outcome == .deployed || deployment.outcome == .alreadyCurrent { ticketReportedUpdateRequired = false }
            await reloadBinding(for: memberID)
        } catch is CancellationError {
            phase = .idle
        } catch let error as RelayDeploymentError {
            guard self.memberID == memberID else { return }
            if case .multipleAccounts(let accounts) = error {
                phase = .chooseAccount(accounts)
            } else if case .accountChanged(let newAccountID) = error {
                phase = .confirmSwitch(accountID: newAccountID)
            } else {
                phase = .problem(Self.problem(for: error))
            }
        } catch {
            guard self.memberID == memberID else { return }
            phase = .problem(Self.problem(forBackend: error))
        }
    }

    private func currentToken(memberID: String) -> String? {
        if !trimmedInput.isEmpty { return trimmedInput }
        guard let stored = try? tokens.token(memberID: memberID), !stored.isEmpty else { return nil }
        return stored
    }

    private func advance(to step: RelayDeployStep) {
        if case .deploying = phase { phase = .deploying(step) }
    }

    private func reloadBinding(for memberID: String) async {
        let generation = deployGeneration
        do {
            let loaded = try await backend.relayBinding()
            guard self.memberID == memberID else { return }
            binding = loaded
            if loaded == nil, hasStoredToken, !isDeploying, generation == deployGeneration {
                // 有權杖就一定綁定過:後台沒有綁定,表示別支手機解綁了。
                try? tokens.setToken(nil, memberID: memberID)
                hasStoredToken = false
                unboundElsewhere = true
            }
            loadFailed = false
            if let loaded { updatedDeviceName = await deviceName(loaded.updatedDeviceID) } else { updatedDeviceName = nil }
        } catch {
            guard self.memberID == memberID else { return }
            loadFailed = true
        }
        if self.memberID == memberID { hasLoaded = true }
    }

    private static func problem(for error: RelayDeploymentError) -> RelayBindingProblem {
        switch error {
        case .tokenRejected: .tokenRejected
        case .tokenInactive: .tokenInactive
        case .insufficientPermission: .insufficientPermission
        case .noAccount: .noAccount
        case .unreachable: .unreachable
        case .cloudflare: .cloudflareRejected
        case .invalidResponse, .multipleAccounts, .accountChanged, .versionUnknown: .somethingWentWrong
        }
    }

    /// 部署之後回報後台時丟出的錯誤(`BackendError`)。
    private static func problem(forBackend error: any Error) -> RelayBindingProblem {
        if case BackendError.signedOut = error { return .signedOut }
        if error is BackendError { return .reportFailed }
        return .somethingWentWrong
    }
}
