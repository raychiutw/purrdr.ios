import Foundation
import Observation
import PurrdrCore

/// 帳號頁的中繼區塊:貼上 Cloudflare API 權杖 → 部署中繼到會員自己的帳號 → 回報後台;權杖只存這支裝置、依會員區分。
///
/// 解綁、回前景重讀與自動更新、權杖清理分別在 `RelayBindingModel+Unbind`、`+Foreground`、`+Tokens`。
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

    public internal(set) var memberID: String?
    public internal(set) var binding: RelayBinding?
    public internal(set) var hasLoaded = false
    public internal(set) var loadFailed = false
    public internal(set) var hasStoredToken = false
    /// 上次更新中繼的裝置名稱(認不得時 `nil`)。
    public internal(set) var updatedDeviceName: String?
    public internal(set) var phase: Phase = .idle
    public var tokenInput = ""
    /// 這次換帳號時原本綁定的帳號 ID:畫面提示使用者自己去刪舊帳號的 Worker。
    public internal(set) var switchedFromAccountID: String?
    /// 解綁時是否一併刪除 Worker(預設勾選;只在 `canOfferWorkerDeletion` 時有效)。
    public var deleteWorkerOnUnbind = true
    /// 回前景時發現後台已沒有綁定(別支手機解綁了),已自動刪掉這支手機的權杖。
    public internal(set) var unboundElsewhere = false
    /// 領中繼憑證時後台標註需要更新:綁定狀態還沒重讀到之前也先提示;更新成功或換會員就清掉。
    public internal(set) var ticketReportedUpdateRequired = false

    /// 解綁成功後呼叫(清掉到期通知)。
    public var onUnbound: (@MainActor () async -> Void)?

    let backend: any RelayBindingBackend
    let tokens: any RelayTokenStore
    let transport: any CloudflareTransport
    let artifact: RelayArtifact?
    let backendURL: String
    let deviceID: @MainActor () -> String?
    let deviceName: @Sendable (String) async -> String?
    let now: @MainActor () -> Date
    var lastForegroundRead: Date?
    /// 每次部署開始加一:讀後台途中若部署過,讀到的「沒有綁定」可能是舊的,不能據此刪權杖。
    var deployGeneration = 0

    /// - Parameter backendURL: 中繼抓憑證公鑰用的後台網址(結尾的 `/` 會去掉)。
    /// - Parameter deviceID: 這支裝置的後台裝置 id(推播裝置 id);讀不到時是 `nil`。
    /// - Parameter deviceName: 把後台的裝置 id 換成名稱(認不得是 `nil`)。
    public init(
        backend: any RelayBindingBackend, tokens: any RelayTokenStore, transport: any CloudflareTransport, artifact: RelayArtifact?,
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

    var trimmedInput: String { tokenInput.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 進帳號頁、下拉重新整理與會員改變時呼叫:換了會員(含登出)先清掉畫面狀態,再讀後台的綁定。
    public func load(for member: Member?) async {
        if member?.id != memberID {
            memberID = member?.id
            clearBindingState()
            hasLoaded = false
            loadFailed = false
            phase = .idle
            unboundElsewhere = false
            ticketReportedUpdateRequired = false
            deleteWorkerOnUnbind = true
            lastForegroundRead = nil
        }
        guard let memberID else {
            hasStoredToken = false
            return
        }
        refreshStoredTokenFlag(memberID: memberID)
        await reloadBinding(for: memberID)
    }

    /// 換會員與解綁共用:回到「沒有綁定、沒有權杖」的畫面狀態。
    func clearBindingState() {
        binding = nil
        updatedDeviceName = nil
        tokenInput = ""
        switchedFromAccountID = nil
        hasStoredToken = false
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
            switch error {
            case .multipleAccounts(let accounts): phase = .chooseAccount(accounts)
            case .accountChanged(let newAccountID): phase = .confirmSwitch(accountID: newAccountID)
            default: phase = .problem(RelayBindingProblem(deployError: error))
            }
        } catch {
            guard self.memberID == memberID else { return }
            phase = .problem(RelayBindingProblem(reportError: error))
        }
    }

    private func advance(to step: RelayDeployStep) {
        if case .deploying = phase { phase = .deploying(step) }
    }

    func reloadBinding(for memberID: String) async {
        let generation = deployGeneration
        do {
            let loaded = try await backend.relayBinding()
            guard self.memberID == memberID else { return }
            binding = loaded
            if loaded == nil, hasStoredToken, !isDeploying, generation == deployGeneration {
                discardTokenAfterUnboundElsewhere(memberID: memberID)
            }
            loadFailed = false
            if let loaded { updatedDeviceName = await deviceName(loaded.updatedDeviceID) } else { updatedDeviceName = nil }
        } catch {
            guard self.memberID == memberID else { return }
            loadFailed = true
        }
        if self.memberID == memberID { hasLoaded = true }
    }
}
