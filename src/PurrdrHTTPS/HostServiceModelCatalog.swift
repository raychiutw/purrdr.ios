import Foundation
import PurrdrCore

/// 經主機服務讀 Claude Code 的模型目錄快取(`model_catalog.read`,#783;SSH 橋接與 HTTPS 共用)。
/// 回覆的 `catalog` 是主機服務內嵌的 context 上限表(只有模型 id 與視窗大小),不含名稱、描述、徽章與 effort,
/// 取代不了公開目錄的備援層,所以 app 只取 `claude_cache`;主機服務太舊(不認得訊息)時丟錯,解析器退到公開目錄。
public struct HostServiceModelCatalogReader: HostModelCatalogReading {
    private let connection: HTTPSHostConnection

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    public func readCache() async throws -> Data? {
        let reply = try await connection.exchange(feature: "model_catalog") { .modelCatalogRead(.init(requestId: $0)) }
        guard case .modelCatalogReadResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.claudeCache.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
    }
}
