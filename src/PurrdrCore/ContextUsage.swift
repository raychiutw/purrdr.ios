import Foundation

/// 一個對話目前的 context 用量(ADR-0023):已用 token 數與(查得到時的)視窗上限。
/// 上限查不到、或同一模型有 200k 與 1M 兩種而分不出來時沒有上限,只顯示 token 數,不猜百分比。
public struct ContextUsage: Equatable, Sendable {
    public var tokens: Int
    public var limit: Int?

    public init(tokens: Int, limit: Int?) {
        self.tokens = tokens
        self.limit = limit
    }

    /// 主機服務隨對話紀錄推送的 context。
    public init(_ context: HostServiceProtocol.TranscriptContext) {
        self.init(tokens: context.tokens, limit: context.limit)
    }

    /// 對話紀錄算出的進度,加上(有的話)status line 回報的上限與比例;status line 的上限優先。什麼都沒讀到是 `nil`。
    public init?(progress: AgentProgress, status: ClaudeSessionStatus?) {
        let limit = status?.contextWindowSize ?? progress.contextLimit
        let positiveLimit = limit.flatMap { $0 > 0 ? $0 : nil }
        if let positiveLimit, let percent = status?.contextPercent {
            self.init(tokens: Int((Double(positiveLimit) * percent / 100).rounded()), limit: positiveLimit)
        } else if let tokens = progress.contextTokens {
            self.init(tokens: tokens, limit: positiveLimit)
        } else {
            return nil
        }
    }

    public var hasLimit: Bool { (limit ?? 0) > 0 }

    /// 已用百分比(0～100);沒有上限時是 `nil`。
    public var percent: Int? {
        guard let limit, limit > 0 else { return nil }
        return min(100, max(0, Int((Double(tokens) * 100 / Double(limit)).rounded())))
    }
}
