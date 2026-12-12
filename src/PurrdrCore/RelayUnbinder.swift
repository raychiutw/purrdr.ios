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
    private let cloudflare: CloudflareClient
    private let backend: any RelayBindingBackend

    public init(transport: any CloudflareTransport, backend: any RelayBindingBackend) {
        self.cloudflare = CloudflareClient(transport: transport)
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
        let url = "\(CloudflareClient.apiBase)/accounts/\(accountID)/workers/scripts/\(RelayDeployer.scriptName)?force=true"
        do {
            let _: CloudflareClient.Ignored = try await cloudflare.call(token: token, .delete, url)
        } catch RelayDeploymentError.cloudflare(let status, _, _) where status == 404 {
            // Worker 本來就不在:當成已刪除。
        }
    }
}
