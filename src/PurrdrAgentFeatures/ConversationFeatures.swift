import PurrdrCore

/// 這段對話能用哪些功能(純值)。只看對話來源與能力,不認來源名稱(purrdr.host#ADR-0042)。
public struct ConversationFeatures: Equatable, Sendable {
    /// 是不是 herdr 的 Pane:畫面判讀、`agent.controls`、在場回報、status line、slash 清單與整合狀態都只有 herdr 有。
    public var herdrPane: Bool

    /// - Parameter source: 其他對話來源;herdr 的對話是 `nil`。
    public init(source: ConversationSource?) {
        herdrPane = source == nil
    }
}
