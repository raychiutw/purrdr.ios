import Foundation

/// 部署沒成功的原因(後台回報失敗時原樣丟出 `BackendError`,不在這裡)。
public enum RelayDeploymentError: Error, Equatable {
    /// 權杖無效(Cloudflare 回 401)。
    case tokenRejected
    /// 權杖已過期或被停用。
    case tokenInactive
    /// 權杖沒有部署需要的權限(Cloudflare 回 403)。
    case insufficientPermission
    case noAccount
    /// 不知道已部署的中繼版本(查不到、後台也沒記),自動更新不敢蓋上去;要使用者明確操作。
    case versionUnknown
    /// 權杖屬於另一個 Cloudflare 帳號(不是目前綁定的):請使用者確認後,帶 `confirmedSwitch` 重試;這時還沒寫任何東西。
    case accountChanged(accountID: String)
    /// 權杖看得到多個帳號:請使用者選一個,再帶 `accountID` 重試。
    case multipleAccounts([CloudflareAccount])
    /// 連不上 Cloudflare。
    case unreachable
    case cloudflare(status: Int, code: Int?, message: String)
    /// 回應不是預期的格式。
    case invalidResponse
}

public struct RelayDeployment: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// 這次上傳了打包的中繼。
        case deployed
        /// 已部署的版本就是打包的版本,沒有上傳。
        case alreadyCurrent
        /// 已部署的版本比打包的新(使用者該更新 App),沒有上傳。
        case newerDeployed(deployedVersion: String)
    }

    public var accountID: String
    /// `wss://purrdr-relay.<子網域>.workers.dev`。
    public var relayURL: String
    /// 部署後(或沿用)的中繼版本。
    public var version: String
    public var outcome: Outcome
    public var tokenID: String
    public var tokenExpiresAt: Date?
    /// 這次是換帳號時,原本綁定的帳號 ID(舊帳號的 Worker 不會自動刪,要提示使用者自己刪)。
    public var previousAccountID: String?

    public init(
        accountID: String, relayURL: String, version: String, outcome: Outcome, tokenID: String, tokenExpiresAt: Date?, previousAccountID: String? = nil
    ) {
        self.previousAccountID = previousAccountID
        self.accountID = accountID
        self.relayURL = relayURL
        self.version = version
        self.outcome = outcome
        self.tokenID = tokenID
        self.tokenExpiresAt = tokenExpiresAt
    }
}

/// 部署進度,給畫面顯示目前在哪一步。
public enum RelayDeployStep: Sendable, Equatable {
    case checkingToken, findingAccount, preparingAddress, uploading, publishing, reporting
}

/// 把打包的中繼部署到會員的 Cloudflare 帳號並回報後台(ADR-0021):只呼叫 Cloudflare API,不經過 wrangler。
public struct RelayDeployer: Sendable {
    public static let scriptName = "purrdr-relay"
    private static let apiBase = CloudflareClient.apiBase

    private let cloudflare: CloudflareClient
    private let backend: any RelayBindingBackend
    private let artifact: RelayArtifact
    private let backendURL: String
    private let deviceID: String
    private let makeSubdomainName: @Sendable () -> String
    private let makeBoundary: @Sendable () -> String

    /// - Parameter backendURL: 中繼抓憑證公鑰用的後台網址,填進 `BACKEND_URL` binding。
    /// - Parameter deviceID: 回報後台時的「上次更新的裝置」(推播裝置 id)。
    public init(
        transport: any CloudflareTransport, backend: any RelayBindingBackend, artifact: RelayArtifact, backendURL: String, deviceID: String,
        makeSubdomainName: @escaping @Sendable () -> String = RelayDeployer.randomSubdomainName,
        makeBoundary: @escaping @Sendable () -> String = { "purrdr-\(UUID().uuidString)" }
    ) {
        self.cloudflare = CloudflareClient(transport: transport)
        self.backend = backend
        self.artifact = artifact
        self.backendURL = backendURL
        self.deviceID = deviceID
        self.makeSubdomainName = makeSubdomainName
        self.makeBoundary = makeBoundary
    }

    /// `purrdr-` 加 8 個小寫英數。
    @Sendable public static func randomSubdomainName() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return "purrdr-" + String((0..<8).map { _ in alphabet.randomElement()! })
    }

    /// - Parameter accountID: 權杖看得到多個帳號時使用者選的帳號。
    /// - Parameter bound: 後台目前的綁定(沒綁定是 `nil`);解出的帳號與它不同就是換帳號,查不到已部署版本時改用它記的版本判斷。
    /// - Parameter confirmedSwitch: 使用者已確認換帳號;沒確認就丟 `accountChanged`,不寫任何東西。
    /// - Parameter isAutomatic: 不是使用者明確操作(自動更新):已部署版本不明時不上傳,丟 `versionUnknown`。
    /// - Parameter progress: 每進入一步呼叫一次。
    public func deploy(
        token: String, accountID: String? = nil, bound: RelayBinding? = nil, confirmedSwitch: Bool = false, isAutomatic: Bool = false,
        progress: (@Sendable (RelayDeployStep) -> Void)? = nil
    ) async throws -> RelayDeployment {
        progress?(.checkingToken)
        let verified = try await cloudflare.verifyToken(token)
        guard verified.status == .active else { throw RelayDeploymentError.tokenInactive }
        let tokenExpiresAt = verified.expiresAt

        progress?(.findingAccount)
        let account = try await resolveAccount(token: token, chosen: accountID)
        let boundHere = bound.flatMap { $0.accountID == account ? $0 : nil }
        let previousAccountID = bound.flatMap { $0.accountID == account ? nil : $0.accountID }
        if previousAccountID != nil, !confirmedSwitch { throw RelayDeploymentError.accountChanged(accountID: account) }
        let accountURL = "\(Self.apiBase)/accounts/\(account)"

        progress?(.preparingAddress)
        let subdomain = try await resolveSubdomain(token: token, accountURL: accountURL)
        let relayHost = "\(Self.scriptName).\(subdomain).workers.dev"

        let scripts: [ScriptEntry] = try await cloudflare.call(token: token, .get, "\(accountURL)/workers/scripts")
        let exists = scripts.contains { $0.id == Self.scriptName }
        var outcome = RelayDeployment.Outcome.deployed
        if exists {
            if let deployed = await deployedVersion(host: relayHost) ?? boundHere?.relayVersion {
                switch RelayUpdatePolicy.relation(bundledVersion: artifact.version, deployedVersion: deployed) {
                case .deployedNewer: outcome = .newerDeployed(deployedVersion: deployed)
                case .same: outcome = .alreadyCurrent
                case .bundledNewer, .incomparable: break
                }
            } else if isAutomatic {
                throw RelayDeploymentError.versionUnknown
            }
        }

        if outcome == .deployed {
            progress?(.uploading)
            try await upload(token: token, accountURL: accountURL, initial: !exists)
            progress?(.publishing)
            let _: CloudflareClient.Ignored = try await cloudflare.call(
                token: token, .post, "\(accountURL)/workers/scripts/\(Self.scriptName)/subdomain",
                json: #"{"enabled":true,"previews_enabled":false}"#)
        }

        progress?(.reporting)
        let relayURL = "wss://\(relayHost)"
        let version = if case .newerDeployed(let deployedVersion) = outcome { deployedVersion } else { artifact.version }
        let bindingMatches = boundHere.map { $0.relayURL == relayURL && $0.relayVersion == version } ?? false
        if outcome == .deployed || !bindingMatches {
            try await backend.bindRelay(accountID: account, relayURL: relayURL, relayVersion: version, deviceID: deviceID)
        }
        try await backend.reportRelayToken(tokenID: verified.id, expiresAt: tokenExpiresAt, deviceID: deviceID)
        return RelayDeployment(
            accountID: account, relayURL: relayURL, version: version, outcome: outcome, tokenID: verified.id, tokenExpiresAt: tokenExpiresAt,
            previousAccountID: previousAccountID)
    }

    // MARK: - 步驟

    private func resolveAccount(token: String, chosen: String?) async throws -> String {
        if let chosen { return chosen }
        let accounts: [AccountEntry] = try await cloudflare.call(token: token, .get, "\(Self.apiBase)/accounts")
        switch accounts.count {
        case 0: throw RelayDeploymentError.noAccount
        case 1: return accounts[0].id
        default: throw RelayDeploymentError.multipleAccounts(accounts.map { CloudflareAccount(id: $0.id, name: $0.name) })
        }
    }

    /// 已有 workers.dev 子網域就沿用,沒有(404 或空的)以隨機名稱建立;名稱被占走就換一個再試。
    private func resolveSubdomain(token: String, accountURL: String) async throws -> String {
        let url = "\(accountURL)/workers/subdomain"
        do {
            let existing: SubdomainEntry = try await cloudflare.call(token: token, .get, url)
            if let name = existing.subdomain, !name.isEmpty { return name }
        } catch RelayDeploymentError.cloudflare(let status, _, _) where status == 404 {
            // 新帳號還沒有子網域:往下建立。
        }
        var lastError: RelayDeploymentError = .invalidResponse
        for _ in 0..<3 {
            let name = makeSubdomainName()
            do {
                let created: SubdomainEntry = try await cloudflare.call(token: token, .put, url, json: #"{"subdomain":"\#(name)"}"#)
                return created.subdomain ?? name
            } catch let error as RelayDeploymentError {
                guard case .cloudflare(let status, _, _) = error, (400..<500).contains(status) else { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    /// 已部署的中繼版本(`GET /version`);查不到(還沒生效、連不上、舊版沒有端點)是 `nil`。
    private func deployedVersion(host: String) async -> String? {
        guard let url = URL(string: "https://\(host)/version"),
              let response = try? await cloudflare.send(CloudflareRequest(method: .get, url: url)), response.status == 200,
              let decoded = try? JSONDecoder().decode(VersionBody.self, from: response.body) else { return nil }
        return decoded.version
    }

    private func upload(token: String, accountURL: String, initial: Bool) async throws {
        let metadata = try artifact.metadata(initial: initial, variables: ["BACKEND_URL": backendURL])
        let boundary = makeBoundary()
        var body = Data()
        func append(_ text: String) { body.append(Data(text.utf8)) }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"metadata\"\r\nContent-Type: application/json\r\n\r\n")
        body.append(metadata)
        append("\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"\(artifact.mainModule)\"; filename=\"\(artifact.mainModule)\"\r\n")
        append("Content-Type: application/javascript+module\r\n\r\n")
        body.append(artifact.module)
        append("\r\n--\(boundary)--\r\n")
        let _: CloudflareClient.Ignored = try await cloudflare.call(
            token: token, .put, "\(accountURL)/workers/scripts/\(Self.scriptName)", body: body,
            contentType: "multipart/form-data; boundary=\(boundary)")
    }

    // MARK: - Cloudflare 回應

    private struct AccountEntry: Decodable, Sendable {
        var id: String
        var name: String
    }

    private struct SubdomainEntry: Decodable, Sendable {
        var subdomain: String?
    }

    private struct ScriptEntry: Decodable, Sendable {
        var id: String
    }

    private struct VersionBody: Decodable {
        var version: String
    }
}
