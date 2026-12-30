/// 模型、推理強度與權限模式由誰控制:herdr 的 Pane,或其他對話來源(#1712)。呼叫端決定,往下傳給連線;
/// 能不能控制只由連線依它判斷一次:herdr 看 `agent_controls*`,其他來源看 `agent_source_controls`,互不代表。
public enum AgentControlSource: Equatable, Sendable {
    case herdrPane
    case conversationSource
}
