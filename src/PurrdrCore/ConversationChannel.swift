import Foundation

/// 聊天通道的請求上限(host#158 協定描述):超過時主機夾到上限，app 先夾以免白送。
public enum ConversationLimits {
    public static let maximumLimit = 1000
    public static let maximumBytes = 8 << 20
}

/// 開啟中的對話:快照與之後推送的增量。`updates` 在追蹤結束(ended)、連線結束或 `close()` 後結束。
public struct ConversationStream: Sendable {
    public let streamID: String
    public let page: HostServiceProtocol.ConversationPage
    public let ended: HostServiceProtocol.TranscriptStreamEnd?
    public let updates: AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>

    public init(
        streamID: String, page: HostServiceProtocol.ConversationPage, ended: HostServiceProtocol.TranscriptStreamEnd?,
        updates: AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>
    ) {
        self.streamID = streamID
        self.page = page
        self.ended = ended
        self.updates = updates
    }
}

/// 主機服務的聊天通道(ADR-0024):主機直接讀對話紀錄、解析後送出;游標由主機產生，app 原樣帶回、不解讀。
public protocol ConversationChannel: Sendable {
    /// 開啟並追蹤一段對話。`cursor` 是上次收到的 `page.cursor`;失效時主機回 `reset` 為 true 的快照。
    func openConversation(path: String, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream

    /// 停止追蹤(只關 `openConversation` 開的串流)。
    func closeConversation(streamID: String) async

    /// 往前翻一頁;`cursor` 是之前的 `page.olderCursor`。
    func readOlderConversation(path: String, cursor: String, limit: Int, maxBytes: Int?) async throws -> HostServiceProtocol.ConversationPage

    /// 列表預覽;讀不到的對話不在結果裡。
    func readConversationPreviews(_ entries: [HostServiceProtocol.TranscriptPreviewEntry]) async throws -> [HostServiceProtocol.ConversationPreview]

    /// subagent 的對話紀錄路徑與父紀錄中的委派訊息。
    func readConversationSubagent(
        path: String, callID: String, agentID: String?, knownChecksum: String?
    ) async throws -> HostServiceProtocol.ConversationSubagentResult

    /// 離開期間 Agent 回覆的輪數與工作分鐘。
    func readConversationAway(path: String, since: String, until: String?) async throws -> HostServiceProtocol.ConversationAwayResult

    /// workflow 進度(由主機解析)。
    func readWorkflowRun(sessionFolder: String, runID: String, knownChecksum: String?) async throws -> HostServiceProtocol.TranscriptWorkflowRunResult

    /// 分頁讀被截斷的工具結果全文(`conversation.tool_output`,主機宣告 `paged_tool_output` 才有,#901)。
    /// `source` 是訊息裡帶的不透明來源,`offset` 是 0 或上一頁的 `nextOffset`。
    func readToolOutput(path: String, source: String, offset: Int, maxBytes: Int) async throws -> ToolOutputPage
}

extension ConversationChannel {
    /// 沒有實作的通道(測試替身、舊連線)視為主機不支援,維持摘錄。
    public func readToolOutput(path: String, source: String, offset: Int, maxBytes: Int) async throws -> ToolOutputPage {
        throw HostServiceError.unsupported("conversation.tool_output")
    }
}

/// 工具結果全文的一頁(遮蔽機密後依 UTF-8 bytes 切;`offset`、`totalBytes` 都是 bytes)。
public struct ToolOutputPage: Sendable, Equatable {
    public var text: String
    public var offset: Int
    /// 下一頁的 offset;`nil` 是最後一頁。
    public var nextOffset: Int?
    public var totalBytes: Int

    public init(text: String, offset: Int, nextOffset: Int?, totalBytes: Int) {
        self.text = text
        self.offset = offset
        self.nextOffset = nextOffset
        self.totalBytes = totalBytes
    }
}

/// 工具輸出分頁的上限(host#200:單頁最多 1 MiB)。
public enum ToolOutputLimits {
    public static let maximumPageBytes = 1 << 20
}
