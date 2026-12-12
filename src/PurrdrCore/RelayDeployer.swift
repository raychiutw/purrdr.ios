import Foundation

/// 部署沒成功的原因。
public enum RelayDeploymentError: Error, Equatable {
    /// 權杖無效(Cloudflare 回 401)。
    case tokenRejected
    /// 權杖已過期或被停用。
    case tokenInactive
    /// 權杖沒有部署需要的權限(Cloudflare 回 403)。
    case insufficientPermission
    case noAccount
    /// 不知道已部署的中繼版本(查不到、本機也沒記),自動更新不敢蓋上去;要使用者明確操作。
    case versionUnknown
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

    public init(accountID: String, relayURL: String, version: String, outcome: Outcome, tokenID: String, tokenExpiresAt: Date?) {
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
    case checkingToken, findingAccount, preparingAddress, uploading, publishing
}

/// 把打包的中繼部署到使用者的 Cloudflare 帳號(ADR-0021、purrdr.ios#1329):只呼叫 Cloudflare API,不經過 wrangler,也不回報後台。
public struct RelayDeployer: Sendable {
    public static let scriptName = "purrdr-relay"
    private static let apiBase = CloudflareClient.apiBase

    private let cloudflare: CloudflareClient
    private let artifact: RelayArtifact
    private let variables: [String: String]
    private let makeSubdomainName: @Sendable () -> String
    private let makeBoundary: @Sendable () -> String

    /// - Parameter variables: 填進產物 manifest `requiredVars` 的 `plain_text` binding(例如 `BACKEND_URL`)。
    public init(
        transport: any CloudflareTransport, artifact: RelayArtifact, variables: [String: String] = [:],
        makeSubdomainName: @escaping @Sendable () -> String = RelayDeployer.randomSubdomainName,
        makeBoundary: @escaping @Sendable () -> String = { "purrdr-\(UUID().uuidString)" }
    ) {
        self.cloudflare = CloudflareClient(transport: transport)
        self.artifact = artifact
        self.variables = variables
        self.makeSubdomainName = makeSubdomainName
        self.makeBoundary = makeBoundary
    }

    /// `purrdr-` 加 8 個小寫英數。
    @Sendable public static func randomSubdomainName() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return "purrdr-" + String((0..<8).map { _ in alphabet.randomElement()! })
    }

    /// - Parameter accountID: 權杖看得到多個帳號時使用者選的帳號。
    /// - Parameter knownVersions: 本機記的各帳號中繼版本(帳號 ID 為鍵);Worker 的 `/version` 查不到時改用這個判斷。
    /// - Parameter isAutomatic: 不是使用者明確操作(自動更新):已部署版本不明時不上傳,丟 `versionUnknown`。
    /// - Parameter progress: 每進入一步呼叫一次。
    public func deploy(
        token: String, accountID: String? = nil, knownVersions: [String: String] = [:], isAutomatic: Bool = false,
        progress: (@Sendable (RelayDeployStep) -> Void)? = nil
    ) async throws -> RelayDeployment {
        progress?(.checkingToken)
        let verified = try await cloudflare.verifyToken(token)
        guard verified.status == .active else { throw RelayDeploymentError.tokenInactive }
        let tokenExpiresAt = verified.expiresAt

        progress?(.findingAccount)
        let account = try await resolveAccount(token: token, chosen: accountID)
        let accountURL = "\(Self.apiBase)/accounts/\(account)"

        progress?(.preparingAddress)
        let subdomain = try await resolveSubdomain(token: token, accountURL: accountURL)
        let relayHost = "\(Self.scriptName).\(subdomain).workers.dev"

        let scripts: [ScriptEntry] = try await cloudflare.call(token: token, .get, "\(accountURL)/workers/scripts")
        let exists = scripts.contains { $0.id == Self.scriptName }
        var outcome = RelayDeployment.Outcome.deployed
        if exists {
            if let deployed = await deployedVersion(host: relayHost) ?? knownVersions[account] {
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

        let relayURL = "wss://\(relayHost)"
        let version = if case .newerDeployed(let deployedVersion) = outcome { deployedVersion } else { artifact.version }
        return RelayDeployment(
            accountID: account, relayURL: relayURL, version: version, outcome: outcome, tokenID: verified.id, tokenExpiresAt: tokenExpiresAt)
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
        let metadata = try artifact.metadata(initial: initial, variables: variables)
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
