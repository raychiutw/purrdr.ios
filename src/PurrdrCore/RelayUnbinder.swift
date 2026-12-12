import Foundation

/// 解綁的結果。
public struct RelayUnbindResult: Sendable, Equatable {
    /// Cloudflare 上的 Worker 已刪除(含本來就不在)。
    public var workerDeleted: Bool

    public init(workerDeleted: Bool) {
        self.workerDeleted = workerDeleted
    }
}

/// 解綁中繼(ADR-0021):可選擇先刪掉會員 Cloudflare 帳號裡的 Worker,再通知後台解綁。
/// 只依賴 Foundation,和 `RelayDeployer` 一樣經注入的傳輸呼叫 Cloudflare。
public struct RelayUnbinder: Sendable {
    private static let apiBase = "https://api.cloudflare.com/client/v4"

    private let transport: any RelayDeployTransport
    private let backend: any RelayBindingBackend

    public init(transport: any RelayDeployTransport, backend: any RelayBindingBackend) {
        self.transport = transport
        self.backend = backend
    }

    /// 這支手機有權杖、而且這個 Cloudflare 帳號沒有其他會員綁定(同一支 Worker 是共用的)時,才能刪除 Worker。
    public static func canDeleteWorker(hasToken: Bool, binding: RelayBinding) -> Bool {
        hasToken && !binding.sharedWithOtherMembers
    }

    /// 要刪除 Worker 時先刪,失敗就丟錯、後台維持綁定;成功(或 Worker 本來就不在)才通知後台解綁。
    /// 不符合 `canDeleteWorker` 時即使 `deleteWorker` 為真也不刪。
    public func unbind(binding: RelayBinding, token: String?, deleteWorker: Bool) async throws -> RelayUnbindResult {
        var workerDeleted = false
        if deleteWorker, let token, Self.canDeleteWorker(hasToken: true, binding: binding) {
            try await deleteRelayWorker(accountID: binding.accountID, token: token)
            workerDeleted = true
        }
        try await backend.unbindRelay()
        return RelayUnbindResult(workerDeleted: workerDeleted)
    }

    private func deleteRelayWorker(accountID: String, token: String) async throws {
        guard let url = URL(string: "\(Self.apiBase)/accounts/\(accountID)/workers/scripts/\(RelayDeployer.scriptName)?force=true") else {
            throw RelayDeploymentError.invalidResponse
        }
        let response: RelayDeployResponse
        do {
            response = try await transport.send(RelayDeployRequest(method: "DELETE", url: url, headers: ["Authorization": "Bearer \(token)"]))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RelayDeploymentError.unreachable
        }
        if (200..<300).contains(response.status) || response.status == 404 { return }
        if response.status == 401 { throw RelayDeploymentError.tokenRejected }
        if response.status == 403 { throw RelayDeploymentError.insufficientPermission }
        let first = (try? JSONDecoder().decode(ErrorBody.self, from: response.body))?.errors?.first
        throw RelayDeploymentError.cloudflare(status: response.status, code: first?.code, message: first?.message ?? "")
    }

    private struct ErrorBody: Decodable {
        var errors: [Entry]?

        struct Entry: Decodable {
            var code: Int?
            var message: String?
        }
    }
}
