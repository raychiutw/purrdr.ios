import Foundation
import Observation
import PurrdrCore

/// 一個聊天裡所有「讀取全文」model 的取得與快取(#901)。
/// - 主機沒宣告 `paged_tool_output`、或對話紀錄還沒定位時不能讀(畫面不提供按鈕,維持摘錄)。
/// - 快取 key 是「對話紀錄路徑 + 來源」:對話紀錄換檔不會拿到舊路徑的 model;同一則輸出重開沿用同一份(已讀進度不丟)。
/// - 最多留 `capacity` 份(限制記憶體),超過淘汰最久沒用的(取用會刷新)。
/// - `canRead` 沒有副作用,畫面計算中可以呼叫;建立只發生在 `model(...)`(使用者按下時)。
@MainActor
@Observable
public final class ToolOutputModels {
    /// 主機是否宣告 `paged_tool_output`(聊天開始時問一次)。
    public var supported = false

    private struct Key: Hashable {
        let path: String
        let source: String
    }

    private let capacity: Int
    @ObservationIgnored private var cache: [Key: ToolOutputModel] = [:]
    /// 最久沒用的在前。
    @ObservationIgnored private var order: [Key] = []

    public init(capacity: Int = 3) {
        self.capacity = capacity
    }

    package var cachedCount: Int { cache.count }

    public func canRead(path: String?) -> Bool { supported && path != nil }

    public func model(
        path: String?, source: String, read: @escaping @Sendable (ToolOutputRequest) async throws -> ToolOutputPage
    ) -> ToolOutputModel? {
        guard supported, let path else { return nil }
        let key = Key(path: path, source: source)
        if let existing = cache[key] {
            order.removeAll { $0 == key }
            order.append(key)
            return existing
        }
        let created = ToolOutputModel { offset, maxBytes in
            try await read(ToolOutputRequest(path: path, source: source, offset: offset, maxBytes: maxBytes))
        }
        cache[key] = created
        order.append(key)
        if order.count > capacity { cache[order.removeFirst()] = nil }
        return created
    }
}
