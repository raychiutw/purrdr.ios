import Foundation
import PurrdrCore
import PurrdrSSH

// 讀 `LocalShellHost` 家目錄裡的真檔案,只在 macOS(`swift test`)提供。
#if os(macOS)

/// 測試替身:扮演有聊天通道能力(`conversation_channel`)的主機服務。
/// 讀 `LocalShellHost` 家目錄裡的 Claude Code 對話紀錄 fixture(真檔案),轉成已解析的訊息頁(`conversation.*` 的形狀);
/// 定位、herdr 等其他操作轉給 SSH 連線。`open` 一律帶 `ended`,不開長駐串流:畫面每次輪詢就帶游標重新開啟,拿檔案新增的部分。
/// 游標是「已讀到的位元組數」。這是測試替身,不是 app 的解析路徑:app 不解析對話紀錄(ADR-0024)。
public struct ShellConversationConnection: ForwardingHostConnection, ConversationPreviewReading {
    public let base: any HostConnection
    private let routing: RoutingHost?

    public init(host: any HostChannel) {
        base = FailingHostConnection(error: FakeHostConnectionError.unsupported)
        routing = host as? RoutingHost
    }

    // MARK: - 定位(主機服務的工作;這裡在家目錄的暫存資料夾裡找檔案)

    public func locateTranscript(_ location: TranscriptLocation) async throws -> TranscriptFile {
        guard let routing else { throw FakeHostConnectionError.unsupported }
        await routing.noteLocate()
        return try ShellTranscriptLocating.locate(location, home: routing.shell.home)
    }

    public func locateSubagent(sessionFolder: String, callID: String) async throws -> String {
        guard routing != nil else { throw FakeHostConnectionError.unsupported }
        return try ShellTranscriptLocating.locateSubagent(sessionFolder: sessionFolder, callID: callID)
    }

    // MARK: - ConversationChannel

    public func openConversation(_ location: ConversationLocation, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream {
        guard let path = location.transcriptPath else { throw FakeHostConnectionError.unsupported }
        let file = try Self.read(path)
        let page: HostServiceProtocol.ConversationPage
        if let consumed = Self.offset(of: cursor), consumed <= file.size, file.isLineBoundary(consumed) {
            page = Self.page(of: file, from: consumed, reset: false, olderCursor: nil)
        } else {
            let start = file.startOffset(keepingLast: limit)
            page = Self.page(of: file, from: start, reset: true, olderCursor: start > 0 ? Self.marker(start) : nil)
        }
        let (updates, _) = AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.makeStream()
        return ConversationStream(streamID: "shell", page: page, ended: .replaced, updates: updates)
    }

    public func closeConversation(streamID: String) async {}

    public func readOlderConversation(
        _ location: ConversationLocation, cursor: String, limit: Int, maxBytes: Int?
    ) async throws -> HostServiceProtocol.ConversationPage {
        guard let path = location.transcriptPath else { throw FakeHostConnectionError.unsupported }
        let file = try Self.read(path)
        guard let end = Self.offset(of: cursor), end <= file.size, file.isLineBoundary(end) else { throw TranscriptReadError.changed }
        let start = file.startOffset(keepingLast: limit, before: end)
        let messages = file.messages(from: start, to: end).map(ConversationMessageEncoder.encode)
        return HostServiceProtocol.ConversationPage(reset: false, messages: messages, olderCursor: start > 0 ? Self.marker(start) : nil)
    }

    public func readConversationPreviews(
        _ entries: [HostServiceProtocol.TranscriptPreviewEntry]
    ) async throws -> [HostServiceProtocol.ConversationPreview] {
        throw FakeHostConnectionError.unsupported
    }

    public func readConversationSubagent(
        path: String, callID: String, agentID: String?, knownChecksum: String?
    ) async throws -> HostServiceProtocol.ConversationSubagentResult {
        let file = try Self.read(path)
        let checksum = "v\(file.size)"
        let subagentPath = try? await base.locateSubagent(sessionFolder: ClaudeTranscript.sessionFolder(ofTranscript: path), callID: callID)
        let delegationMessages = file.messages(from: 0, to: file.size).compactMap(Self.delegationOnly)
        let messages = knownChecksum == checksum ? nil : delegationMessages.map(ConversationMessageEncoder.encode)
        return HostServiceProtocol.ConversationSubagentResult(
            requestId: "shell", subagentPath: subagentPath, checksum: checksum, messages: messages)
    }

    public func readConversationAway(path: String, since: String, until: String?) async throws -> HostServiceProtocol.ConversationAwayResult {
        let file = try Self.read(path)
        guard let sinceDate = ConversationTimestamp.date(from: since) else { throw TranscriptReadError.invalidReference }
        let untilDate = until.flatMap(ConversationTimestamp.date(from:))
        let away = Self.away(file.messages(from: 0, to: file.size), since: sinceDate, until: untilDate)
        return HostServiceProtocol.ConversationAwayResult(requestId: "shell", turns: away.turns, workMinutes: away.workMinutes)
    }

    public func readWorkflowRun(
        sessionFolder: String, runID: String, knownChecksum: String?
    ) async throws -> HostServiceProtocol.TranscriptWorkflowRunResult {
        throw FakeHostConnectionError.unsupported
    }

    // MARK: - ConversationPreviewReading

    public func conversationPreviewReadings(of requests: [PreviewRequest]) async throws -> [String: PreviewReading] {
        var readings: [String: PreviewReading] = [:]
        await routing?.notePreviewRead(keys: requests.map(\.key))
        for request in requests {
            guard let location = request.target.location, let located = try? await locateTranscript(location) else { continue }
            let file = try Self.read(located.path)
            let version = PreviewVersion("v\(file.size)")
            if request.knownVersion == version {
                readings[request.key] = PreviewReading(version: version, change: .unchanged, preview: nil)
                continue
            }
            var preview = Conversation.preview(of: file.messages(from: 0, to: file.size))
            if preview != nil {
                let progress = AgentProgress(host: file.progress())
                preview?.progress = progress.isEmpty ? nil : progress
            }
            readings[request.key] = PreviewReading(version: version, change: .whole, preview: preview)
        }
        return readings
    }

    // MARK: - 讀檔與頁面

    private static func marker(_ offset: Int) -> String { "bytes:\(offset)" }

    private static func offset(of cursor: String?) -> Int? {
        guard let cursor, cursor.hasPrefix("bytes:") else { return nil }
        return Int(cursor.dropFirst("bytes:".count))
    }

    private static func read(_ path: String) throws -> TranscriptFileLines {
        guard let data = FileManager.default.contents(atPath: path) else { throw TranscriptReadError.absent }
        return TranscriptFileLines(data: data)
    }

    private static func page(
        of file: TranscriptFileLines, from start: Int, reset: Bool, olderCursor: String?
    ) -> HostServiceProtocol.ConversationPage {
        let messages = file.messages(from: start, to: file.size).map(ConversationMessageEncoder.encode)
        var page = HostServiceProtocol.ConversationPage(reset: reset, messages: messages, cursor: marker(file.size), olderCursor: olderCursor)
        // 有新增的位元組就帶進度:權限模式行不是訊息,但進度(權限模式)仍要更新。
        guard reset || !messages.isEmpty || start < file.size else { return page }
        page.metadata = ConversationFixturePages.metadata(lines: file.lines)
        page.progress = file.progress()
        return page
    }

    private static func delegationOnly(_ message: TranscriptMessage) -> TranscriptMessage? {
        let parts = message.parts.filter { part in
            switch part {
            case .delegation, .toolResult, .taskNotification, .handBack: true
            default: false
            }
        }
        guard !parts.isEmpty else { return nil }
        return TranscriptMessage(id: message.id, role: message.role, date: message.date, isSidechain: message.isSidechain, parts: parts)
    }

    /// 離開期間(`since` 之後、`until` 以前)Agent 回覆過的輪數與工作分鐘。
    private static func away(_ messages: [TranscriptMessage], since: Date, until: Date?) -> (turns: Int, workMinutes: Int) {
        var turns = 0
        var seconds: TimeInterval = 0
        var dates: [Date] = []
        var hasReply = false
        func closeTurn() {
            if hasReply {
                turns += 1
                if let first = dates.min(), let last = dates.max() { seconds += last.timeIntervalSince(first) }
            }
            dates = []
            hasReply = false
        }
        for message in messages {
            guard let date = message.date, date > since, until.map({ date <= $0 }) ?? true else { continue }
            if message.role == .user { closeTurn() }
            dates.append(date)
            if message.role == .assistant, message.parts.contains(where: { if case .text = $0 { true } else { false } }) { hasReply = true }
        }
        closeTurn()
        return (turns, Int((seconds / 60).rounded()))
    }
}

/// 一個對話紀錄檔的完整行(尾端還沒寫完的行不算)與每行的起點位元組。
struct TranscriptFileLines {
    let lines: [String]
    private let starts: [Int]
    let size: Int

    init(data: Data) {
        var lines: [String] = []
        var starts: [Int] = []
        var offset = 0
        for record in data.split(separator: 0x0A, omittingEmptySubsequences: false).dropLast() {
            starts.append(offset)
            lines.append(String(decoding: record, as: UTF8.self))
            offset += record.count + 1
        }
        self.lines = lines
        self.starts = starts
        size = offset
    }

    func isLineBoundary(_ offset: Int) -> Bool { offset == size || starts.contains(offset) }

    /// 保留最後 `count` 行的起點;`end` 之前的行才算(往前翻用)。
    func startOffset(keepingLast count: Int, before end: Int? = nil) -> Int {
        let candidates = starts.filter { $0 < (end ?? size) }
        guard candidates.count > count else { return 0 }
        return candidates[candidates.count - max(count, 1)]
    }

    func messages(from start: Int, to end: Int) -> [TranscriptMessage] {
        var seen = Set<String>()
        let parsed = HostSideClaudeTranscript.withDelegationResults(
            zip(starts, lines).filter { $0.0 >= start && $0.0 < end }.flatMap { HostSideClaudeTranscript.messages(in: $0.1) })
        return parsed.filter { seen.insert($0.id).inserted }
    }

    /// 主機算好的進度:context、待辦、權限模式與看過的權限模式。
    func progress() -> HostServiceProtocol.ConversationProgress { ConversationFixturePages.progress(lines: lines) }
}

#endif
