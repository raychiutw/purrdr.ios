import Foundation

/// subagent 的讀取結果(`conversation.subagent`)。
public struct SubagentRead: Sendable, Equatable {
    /// subagent 對話紀錄的路徑;主機還沒有時為 `nil`。
    public var path: String?
    /// 父紀錄中提到這個委派的行的 checksum,下次帶回。
    public var checksum: String
    /// 那些行解出的訊息;checksum 與已知的相同時為 `nil`。
    public var messages: [TranscriptMessage]?

    public init(path: String?, checksum: String, messages: [TranscriptMessage]?) {
        self.path = path
        self.checksum = checksum
        self.messages = messages
    }
}

extension TranscriptReader {
    /// subagent 的路徑與父紀錄的委派訊息(ADR-0024);連線沒有聊天通道時丟需要更新主機服務。
    public func subagent(parentTranscript path: String, callID: String, agentID: String?, knownChecksum: String?) async throws -> SubagentRead {
        guard Self.isValidPath(path), ClaudeTranscript.isSafeDelegationID(callID),
              agentID.map(ClaudeTranscript.isSafeDelegationID) ?? true else { throw TranscriptReadError.invalidReference }
        let channel = try await requireConversation()
        let result = try await channel.readConversationSubagent(path: path, callID: callID, agentID: agentID, knownChecksum: knownChecksum)
        return SubagentRead(
            path: result.subagentPath.flatMap { Self.isValidPath($0) ? $0 : nil }, checksum: result.checksum,
            messages: result.messages.map { $0.compactMap(JournalMessageDecoder.decode) })
    }

    /// 分頁讀被截斷的工具結果全文(#901);連線沒有聊天通道或主機不支援時丟錯,畫面維持摘錄。
    public func toolOutputPage(_ request: ToolOutputRequest) async throws -> ToolOutputPage {
        guard Self.isValidPath(request.path) else { throw TranscriptReadError.invalidReference }
        return try await requireConversationChannel().readToolOutput(request)
    }

    /// 這條連線的主機支不支援分頁讀工具輸出(沒有聊天通道也是不支援)。
    public func supportsPagedToolOutput() async -> Bool {
        guard let channel = conversationChannel else { return false }
        return await channel.supportsPagedToolOutput()
    }

    /// 離開期間的輪數與工作分鐘(由主機算);連線沒有聊天通道時丟需要更新主機服務。
    public func awayDigest(path: String, since: Date, until: Date?) async throws -> AwayDigest {
        guard Self.isValidPath(path) else { throw TranscriptReadError.invalidReference }
        let channel = try await requireConversation()
        let result = try await channel.readConversationAway(
            path: path, since: ConversationTimestamp.string(from: since), until: until.map(ConversationTimestamp.string(from:)))
        return result.digest
    }
}
