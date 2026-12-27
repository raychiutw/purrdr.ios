import Foundation
import PurrdrCore

/// 假連線扮演有聊天通道能力(`conversation_channel`)的主機服務:把 `serveTranscript` 設的定位、視窗與尾端伺服器(Claude Code 行)
/// 轉成已解析的訊息頁(`conversation.*` 的形狀)。追蹤沿用 `followTranscript` 的紀錄與 `send(_:toFollow:)`:
/// 開啟聊天通道就開一個追蹤,推送的新行轉成 `conversation.update`。游標是「已讀到的位元組位置」。
/// 這是測試替身,不是 app 的解析路徑:app 不解析對話紀錄(ADR-0024)。
extension FakeHostConnection: ConversationChannel {
    public func openConversation(_ location: ConversationLocation, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream {
        guard let path = location.transcriptPath else { throw FakeHostConnectionError.unsupported }
        let opened: (page: HostServiceProtocol.ConversationPage, end: Int)
        if let position = Self.position(of: cursor) {
            opened = try await incrementalPage(path: path, from: position, limit: limit, maxBytes: maxBytes)
        } else {
            opened = try await snapshotPage(path: path, size: locatedSizes[path], limit: limit, maxBytes: maxBytes)
        }
        let events = await followTranscript(path: path, from: opened.end, pace: TranscriptFollowPace(interval: .seconds(2)))
        let (updates, continuation) = AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.makeStream()
        let relay = Task { await self.relayFollow(events, path: path, limit: limit, maxBytes: maxBytes, into: continuation) }
        continuation.onTermination = { _ in relay.cancel() }
        return ConversationStream(streamID: "fake-\(UUID().uuidString)", page: opened.page, ended: nil, updates: updates)
    }

    public func closeConversation(streamID: String) async {}

    public func readOlderConversation(
        _ location: ConversationLocation, cursor: String, limit: Int, maxBytes: Int?
    ) async throws -> HostServiceProtocol.ConversationPage {
        guard let path = location.transcriptPath else { throw FakeHostConnectionError.unsupported }
        guard let end = Self.position(of: cursor) else { throw TranscriptReadError.changed }
        var chunk = try await readTranscriptWindow(path: path, end: end, lines: limit, maxBytes: maxBytes ?? 0)
        if chunk.lines.isEmpty, chunk.start > 0 { chunk = try await readTranscriptWindow(path: path, end: end, lines: 1, maxBytes: 0) }
        conversationLines[path] = chunk.lines + (conversationLines[path] ?? [])
        conversationFolds[path] = nil
        let messages = ConversationFixturePages.messages(in: chunk.lines).map(ConversationMessageEncoder.encode)
        return HostServiceProtocol.ConversationPage(reset: false, messages: messages, olderCursor: chunk.start > 0 ? Self.marker(chunk.start) : nil)
    }

    public func readConversationPreviews(
        _ entries: [HostServiceProtocol.TranscriptPreviewEntry]
    ) async throws -> [HostServiceProtocol.ConversationPreview] {
        throw FakeHostConnectionError.unsupported
    }

    public func readConversationSubagent(
        path: String, callID: String, agentID: String?, knownChecksum: String?
    ) async throws -> HostServiceProtocol.ConversationSubagentResult {
        throw FakeHostConnectionError.unsupported
    }

    public func readConversationAway(path: String, since: String, until: String?) async throws -> HostServiceProtocol.ConversationAwayResult {
        throw FakeHostConnectionError.unsupported
    }

    public func readWorkflowRun(
        sessionFolder: String, runID: String, knownChecksum: String?
    ) async throws -> HostServiceProtocol.TranscriptWorkflowRunResult {
        throw FakeHostConnectionError.unsupported
    }

    // MARK: - 頁面

    private static func marker(_ position: Int) -> String { "pos:\(position)" }

    private static func position(of cursor: String?) -> Int? {
        guard let cursor, cursor.hasPrefix("pos:") else { return nil }
        return Int(cursor.dropFirst("pos:".count))
    }

    /// 以 `size`(沒給就探測一次尾端)為終點的最後一個視窗,整份換上。
    private func snapshotPage(
        path: String, size: Int?, limit: Int, maxBytes: Int?
    ) async throws -> (page: HostServiceProtocol.ConversationPage, end: Int) {
        var end = size ?? 0
        if size == nil {
            end = try await readTranscriptTail(path: path, from: TranscriptReader.probeCursor, limit: 64 << 10, catchUp: false).size
        }
        var chunk = try await readTranscriptWindow(path: path, end: end, lines: limit, maxBytes: maxBytes ?? 0)
        if chunk.lines.isEmpty, chunk.start > 0 { chunk = try await readTranscriptWindow(path: path, end: end, lines: 1, maxBytes: 0) }
        conversationLines[path] = chunk.lines
        conversationFolds[path] = nil
        return (page(for: chunk, path: path, reset: true, olderCursor: chunk.start > 0 ? Self.marker(chunk.start) : nil), chunk.end)
    }

    /// 游標之後新增的行;接不上(檔案變短、落後太多)就改讀快照。
    private func incrementalPage(
        path: String, from position: Int, limit: Int, maxBytes: Int?
    ) async throws -> (page: HostServiceProtocol.ConversationPage, end: Int) {
        let read = try await readTranscriptTail(path: path, from: position, limit: TranscriptReader.catchUpLimit, catchUp: true)
        switch read.tail {
        case .unchanged:
            return (HostServiceProtocol.ConversationPage(reset: false, messages: [], cursor: Self.marker(position)), position)
        case .appended(let chunk):
            conversationLines[path, default: []] += chunk.lines
            return (page(for: chunk, path: path, reset: false, olderCursor: nil), chunk.end)
        case .tooFarBehind(let size), .shrank(let size):
            return try await snapshotPage(path: path, size: size, limit: limit, maxBytes: maxBytes)
        }
    }

    private func page(
        for chunk: TranscriptChunk, path: String, reset: Bool, olderCursor: String?
    ) -> HostServiceProtocol.ConversationPage {
        let messages = ConversationFixturePages.messages(in: chunk.lines).map(ConversationMessageEncoder.encode)
        var page = HostServiceProtocol.ConversationPage(reset: reset, messages: messages, cursor: Self.marker(chunk.end), olderCursor: olderCursor)
        guard reset || !messages.isEmpty else { return page }
        let lines = conversationLines[path] ?? chunk.lines
        // 行是追加進來的:接著折新增的部分;往前補讀或換整份時 `conversationFolds` 已清掉,從頭折一次。
        var fold = conversationFolds[path] ?? ConversationFixturePages.Fold()
        fold.catchUp(to: lines)
        conversationFolds[path] = fold
        page.metadata = fold.metadata
        page.progress = fold.progress
        return page
    }

    /// 追蹤推送的新行轉成 `conversation.update`;接不上時整份換上快照後結束(同主機連線的約定)。
    private func relayFollow(
        _ events: AsyncThrowingStream<TranscriptFollowEvent, any Error>, path: String, limit: Int, maxBytes: Int?,
        into continuation: AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.Continuation
    ) async {
        do {
            for try await event in events {
                switch event {
                case .appended(let chunk):
                    conversationLines[path, default: []] += chunk.lines
                    continuation.yield(HostServiceProtocol.ConversationUpdate(
                        streamId: "fake", page: page(for: chunk, path: path, reset: false, olderCursor: nil)))
                case .replaced(let size):
                    let snapshot = try await snapshotPage(path: path, size: size, limit: limit, maxBytes: maxBytes)
                    continuation.yield(HostServiceProtocol.ConversationUpdate(streamId: "fake", page: snapshot.page))
                    continuation.finish()
                    return
                }
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }
}
