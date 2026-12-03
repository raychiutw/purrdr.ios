import Foundation
import PurrdrCore

/// HTTPS 的聊天通道(ADR-0024)。
extension HTTPSHostConnection: ConversationChannel {
    public func openConversation(path: String, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream {
        throw HostServiceError.unsupported("conversation")
    }

    public func closeConversation(streamID: String) async {}

    public func readOlderConversation(path: String, cursor: String, limit: Int, maxBytes: Int?) async throws -> HostServiceProtocol.ConversationPage {
        throw HostServiceError.unsupported("conversation")
    }

    public func readConversationPreviews(_ entries: [HostServiceProtocol.TranscriptPreviewEntry]) async throws -> [HostServiceProtocol.ConversationPreview] {
        throw HostServiceError.unsupported("conversation")
    }

    public func readConversationSubagent(
        path: String, callID: String, agentID: String?, knownChecksum: String?
    ) async throws -> HostServiceProtocol.ConversationSubagentResult {
        throw HostServiceError.unsupported("conversation")
    }

    public func readConversationAway(path: String, since: String, until: String?) async throws -> HostServiceProtocol.ConversationAwayResult {
        throw HostServiceError.unsupported("conversation")
    }

    public func readWorkflowRun(sessionFolder: String, runID: String, knownChecksum: String?) async throws -> HostServiceProtocol.TranscriptWorkflowRunResult {
        throw HostServiceError.unsupported("conversation")
    }
}
