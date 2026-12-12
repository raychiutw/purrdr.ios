import Foundation
import Observation
import PurrdrCore

/// 帳號頁的中繼服務清單(purrdr.ios#1311、#1329):貼上 Cloudflare API 權杖 → 部署中繼到使用者自己的帳號 → 記進清單。
/// 以 Cloudflare 帳號 ID 為鍵、一支手機可有多筆;權杖存 Keychain、清單存本機,與會員登入狀態無關,也不呼叫後台。
///
/// 回前景與自動更新、移除與刪除 Worker 分別在 `RelayBindingModel+Foreground`、`+Removal`。
@MainActor
@Observable
public final class RelayBindingModel {
    public enum Phase: Equatable, Sendable {
        case idle
        case deploying(RelayDeployStep)
        /// 權杖看得到多個帳號,等使用者選(選好呼叫 `deploy(accountID:)`)。
        case chooseAccount([CloudflareAccount])
        case done(RelayDeployment.Outcome)
        /// 已從這支手機移除該帳號的中繼服務(Cloudflare 上的 Worker 沒動)。
        case removed(accountID: String)
        /// 已刪除該帳號在 Cloudflare 上的 Worker,並一併從這支手機移除。
        case workerDeleted(accountID: String)
        case problem(RelayBindingProblem)
    }

    /// 要求刪除 Worker 後等使用者確認時顯示:這支手機上還在用它的主機。
    public struct WorkerDeletionPrompt: Equatable, Sendable {
        public var accountID: String
        public var relayURL: String
        public var hostNames: [String]
    }

    public internal(set) var services: [RelayService] = []
    public internal(set) var phase: Phase = .idle
    public var tokenInput = ""
    public internal(set) var workerDeletionPrompt: WorkerDeletionPrompt?
    /// 存有權杖的帳號 ID(畫面不必每次讀 Keychain)。
    public internal(set) var accountIDsWithToken: Set<String> = []

    /// 清單或權杖變了就呼叫(重排到期通知)。
    public var onServicesChanged: (@MainActor () async -> Void)?
    /// 這支手機上用某個中繼網址的主機名稱(組合根接上主機清單);刪除 Worker 前列給使用者看。
    public var hostNamesUsingRelay: @MainActor (_ relayURL: String) -> [String] = { _ in [] }

    let serviceStore: any RelayServiceStore
    let tokens: any RelayTokenStore
    let transport: any CloudflareTransport
    let artifact: RelayArtifact?
    let variables: [String: String]
    let now: @MainActor () -> Date
    var lastForegroundCheck: Date?

    /// - Parameter variables: 填進中繼產物 `requiredVars` 的變數(例如 `BACKEND_URL`)。
    public init(
        services: any RelayServiceStore, tokens: any RelayTokenStore, transport: any CloudflareTransport, artifact: RelayArtifact?,
        variables: [String: String] = [:], now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.serviceStore = services
        self.tokens = tokens
        self.transport = transport
        self.artifact = artifact
        self.variables = variables
        self.now = now
    }

    public var isDeploying: Bool {
        if case .deploying = phase { return true }
        return false
    }

    public var hasServices: Bool { !services.isEmpty }

    /// 不在部署中,而且有輸入的權杖。
    public var canDeploy: Bool { !isDeploying && !trimmedInput.isEmpty }

    var trimmedInput: String { tokenInput.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func hasToken(accountID: String) -> Bool { accountIDsWithToken.contains(accountID) }

    /// 這個帳號的 Worker 比這版 App 打包的新:要先更新 App(沒有打包中繼程式時不判斷)。
    public func needsAppUpdate(for accountID: String) -> Bool {
        guard let artifact, let service = services.first(where: { $0.accountID == accountID }) else { return false }
        return RelayUpdatePolicy.isDeployedNewer(bundledVersion: artifact.version, deployedVersion: service.version)
    }

    /// 這版 App 打包的中繼比這個帳號已記的新:可以更新(要有該帳號的權杖才做得了)。
    public func isUpdateAvailable(for accountID: String) -> Bool {
        guard let artifact, let service = services.first(where: { $0.accountID == accountID }) else { return false }
        return RelayUpdatePolicy.shouldAutoUpdate(bundledVersion: artifact.version, deployedVersion: service.version)
    }

    /// 進帳號頁、下拉重新整理與回前景時呼叫:從本機重讀清單與哪些帳號有權杖。
    public func load() {
        services = serviceStore.load()
        accountIDsWithToken = Set(services.map(\.accountID).filter { tokens.storedToken(accountID: $0) != nil })
    }

    /// 以輸入框的權杖部署(新增中繼服務,或同一個帳號換新權杖)。
    /// - Parameter accountID: 權杖看得到多個帳號時使用者選的帳號。
    public func deploy(accountID: String? = nil) async {
        guard !isDeploying else { return }
        guard !trimmedInput.isEmpty else {
            phase = .problem(.tokenMissing)
            return
        }
        phase = await deployOnce(token: trimmedInput, accountID: accountID, isAutomatic: false)
    }

    /// 使用者明確要更新某個中繼服務:用該帳號存的權杖。
    public func update(accountID: String) async {
        guard !isDeploying else { return }
        guard let token = tokens.storedToken(accountID: accountID) else {
            phase = .problem(.tokenMissing)
            return
        }
        phase = await deployOnce(token: token, accountID: accountID, isAutomatic: false)
    }

    /// 部署一次並把結果寫進權杖庫與清單;回傳這次之後的畫面狀態(呼叫端決定要不要採用)。
    func deployOnce(token: String, accountID: String?, isAutomatic: Bool) async -> Phase {
        guard let artifact else { return .problem(.unavailable) }
        phase = .deploying(.checkingToken)
        let knownVersions = Dictionary(services.map { ($0.accountID, $0.version) }, uniquingKeysWith: { first, _ in first })
        let deployer = RelayDeployer(transport: transport, artifact: artifact, variables: variables)
        do {
            let deployment = try await deployer.deploy(token: token, accountID: accountID, knownVersions: knownVersions, isAutomatic: isAutomatic) { [weak self] step in
                Task { @MainActor in self?.advance(to: step) }
            }
            do {
                try tokens.setToken(token, accountID: deployment.accountID)
            } catch {
                return .problem(.saveFailed)
            }
            serviceStore.upsert(RelayService(
                accountID: deployment.accountID, relayURL: deployment.relayURL, version: deployment.version, tokenID: deployment.tokenID,
                tokenExpiresAt: deployment.tokenExpiresAt))
            load()
            if !isAutomatic { tokenInput = "" }
            await onServicesChanged?()
            return .done(deployment.outcome)
        } catch is CancellationError {
            return .idle
        } catch let error as RelayDeploymentError {
            if case .multipleAccounts(let accounts) = error { return .chooseAccount(accounts) }
            return .problem(RelayBindingProblem(deployError: error))
        } catch {
            return .problem(.somethingWentWrong)
        }
    }

    private func advance(to step: RelayDeployStep) {
        if case .deploying = phase { phase = .deploying(step) }
    }
}
