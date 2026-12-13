import Foundation

/// 明確刪除某個 Cloudflare 帳號裡的 Worker(purrdr.ios#1329);只呼叫 Cloudflare,與後台、手機上的清單無關。
/// 只依賴 Foundation,和 `RelayDeployer` 一樣經注入的傳輸呼叫 Cloudflare。
public struct RelayWorkerRemover: Sendable {
    private let cloudflare: CloudflareClient

    public init(transport: any CloudflareTransport) {
        self.cloudflare = CloudflareClient(transport: transport)
    }

    /// 帶 `force` 刪除;Worker 本來就不在(404)視為已刪除,其他失敗丟錯。
    public func deleteWorker(accountID: String, token: String) async throws {
        let url = "\(CloudflareClient.apiBase)/accounts/\(accountID)/workers/scripts/\(RelayDeployer.scriptName)?force=true"
        do {
            let _: CloudflareClient.Ignored = try await cloudflare.call(token: token, .delete, url)
        } catch RelayDeploymentError.cloudflare(let status, _, _) where status == 404 {
            // Worker 本來就不在:當成已刪除。
        }
    }
}
