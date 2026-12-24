import Foundation
import PurrdrCore

/// HTTPS 的聊天通道(ADR-0024)。游標由主機產生，原樣帶回;`conversation.close` 只關 `conversation.open` 開的串流。
extension HTTPSHostConnection: ConversationChannel {
    /// 聊天通道要主機服務回報 `conversation_channel`;更舊的要求更新。
    private func requireConversationChannel() async throws {
        let welcome = try await hostServiceInfo()
        guard welcome.features?.contains("conversation_channel") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.conversationChannel, installedVersion: welcome.hostServiceVersion)
        }
    }

    public func openConversation(_ location: ConversationLocation, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream {
        guard location.isSafe else { throw TranscriptReadError.invalidReference }
        try await requireConversationChannel()
        let session = try await liveSession()
        let streamID = await session.makeStreamID()
        let messages = await session.openStream(streamID)
        let result: HostServiceProtocol.ConversationOpenResult
        do {
            let reply = try await relocatingIfNeeded(location) {
                try await withDeadline(HostCommandDeadline.maximumRead) {
                    try await self.send(on: session) {
                        .conversationOpen(.init(
                            requestId: $0, streamId: streamID, path: location.transcriptPath, conversation: location.hostReference, limit: Self.clampedLimit(limit),
                            maxBytes: maxBytes.map(Self.clampedBytes), cursor: cursor))
                    }
                }
            }
            guard case .conversationOpenResult(let opened) = reply else { throw HostServiceError.unexpectedResponse }
            result = opened
        } catch {
            await session.closeStream(streamID)
            throw error
        }
        let (updates, continuation) = AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.makeStream()
        if result.ended != nil {
            await session.closeStream(streamID)
            continuation.finish()
        } else {
            let forwarding = Task {
                do {
                    for try await case .conversationUpdate(let update) in messages {
                        continuation.yield(update)
                        if update.ended != nil { break }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in forwarding.cancel() }
        }
        return ConversationStream(streamID: streamID, page: result.page, ended: result.ended, updates: updates)
    }

    public func closeConversation(streamID: String) async {
        // 只用現有連線:斷線時直接返回,不重新撥號(SSH 橋接會因此跳 Tailscale 驗證或重跑 ssh-pair)。
        guard let session = await existingSession() else { return }
        await session.closeStream(streamID)
        guard await session.isOpen else { return }
        _ = try? await session.request { .conversationClose(.init(requestId: $0, streamId: streamID)) }
    }

    public func readOlderConversation(_ location: ConversationLocation, cursor: String, limit: Int, maxBytes: Int?) async throws -> HostServiceProtocol.ConversationPage {
        guard location.isSafe else { throw TranscriptReadError.invalidReference }
        try await requireConversationChannel()
        let reply = try await relocatingIfNeeded(location) {
            try await withDeadline(HostCommandDeadline.maximumRead) {
                try await self.send {
                    .conversationOlder(.init(
                        requestId: $0, path: location.transcriptPath, conversation: location.hostReference, cursor: cursor, limit: Self.clampedLimit(limit), maxBytes: maxBytes.map(Self.clampedBytes)))
                }
            }
        }
        guard case .conversationOlderResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.page
    }

    public func readConversationPreviews(_ entries: [HostServiceProtocol.TranscriptPreviewEntry]) async throws -> [HostServiceProtocol.ConversationPreview] {
        try await requireConversationChannel()
        // 一個請求只能全是路徑或全是不透明參照(purrdr.host#446),混用主機回 invalid_message。
        let byPath = entries.filter { $0.conversation == nil }
        let byReference = entries.filter { $0.conversation != nil }
        var previews: [HostServiceProtocol.ConversationPreview] = []
        for group in [byPath, byReference] where !group.isEmpty {
            let reply = try await withDeadline(HostCommandDeadline.standard) {
                try await self.send { .conversationPreviews(.init(requestId: $0, entries: group)) }
            }
            guard case .conversationPreviewsResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
            previews += result.previews
        }
        return previews
    }

    /// 路徑讀取被拒時重新定位再讀一次;不透明參照沒有可重新定位的東西(新的參照來自下一次 Agent 列表)。
    private func relocatingIfNeeded<T>(_ location: ConversationLocation, _ operation: () async throws -> T) async throws -> T {
        guard let path = location.transcriptPath else { return try await operation() }
        return try await relocatingIfNeeded(path: path, operation)
    }

    public func readConversationSubagent(
        path: String, callID: String, agentID: String?, knownChecksum: String?
    ) async throws -> HostServiceProtocol.ConversationSubagentResult {
        try await requireConversationChannel()
        let reply = try await relocatingIfNeeded(path: path) {
            try await withDeadline(HostCommandDeadline.standard) {
                try await self.send {
                    .conversationSubagent(.init(requestId: $0, path: path, callId: callID, agentId: agentID, knownChecksum: knownChecksum))
                }
            }
        }
        guard case .conversationSubagentResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result
    }

    public func readConversationAway(path: String, since: String, until: String?) async throws -> HostServiceProtocol.ConversationAwayResult {
        try await requireConversationChannel()
        let reply = try await relocatingIfNeeded(path: path) {
            try await withDeadline(HostCommandDeadline.standard) {
                try await self.send { .conversationAway(.init(requestId: $0, path: path, since: since, until: until)) }
            }
        }
        guard case .conversationAwayResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result
    }

    public func readWorkflowRun(sessionFolder: String, runID: String, knownChecksum: String?) async throws -> HostServiceProtocol.TranscriptWorkflowRunResult {
        try await requireConversationChannel()
        let parent = sessionFolder + ".jsonl"
        let reply = try await relocatingIfNeeded(path: parent) {
            try await withDeadline(HostCommandDeadline.standard) {
                try await self.send { .transcriptWorkflowRun(.init(requestId: $0, path: parent, runId: runID, knownChecksum: knownChecksum)) }
            }
        }
        guard case .transcriptWorkflowRunResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result
    }

    public func supportsPagedToolOutput() async -> Bool {
        guard let welcome = try? await hostServiceInfo() else { return false }
        return HostServiceFeature.pagedToolOutput.isAdvertised(in: welcome.features)
    }

    public func readToolOutput(_ request: ToolOutputRequest) async throws -> ToolOutputPage {
        guard TranscriptReader.isValidPath(request.path) else { throw TranscriptReadError.invalidReference }
        // 沒宣告旗標的舊主機不送請求:畫面維持摘錄。
        guard await supportsPagedToolOutput() else { throw HostServiceError.unsupported("conversation.tool_output") }
        let size = ToolOutputLimits.clampedPageBytes(request.maxBytes)
        let reply = try await relocatingIfNeeded(path: request.path) {
            try await withDeadline(HostCommandDeadline.maximumRead) {
                try await self.send {
                    .conversationToolOutput(.init(
                        requestId: $0, path: request.path, source: request.source, offset: max(request.offset, 0), maxBytes: size))
                }
            }
        }
        guard case .conversationToolOutputResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return ToolOutputPage(text: result.text, offset: result.offset, nextOffset: result.nextOffset, totalBytes: result.totalBytes)
    }

    private static func clampedLimit(_ limit: Int) -> Int { min(max(limit, 1), ConversationLimits.maximumLimit) }

    private static func clampedBytes(_ bytes: Int) -> Int { min(max(bytes, 1), ConversationLimits.maximumBytes) }
}
