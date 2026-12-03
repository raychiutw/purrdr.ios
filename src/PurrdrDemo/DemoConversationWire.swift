import Foundation
import PurrdrCore

/// Demo 主機的聊天通道回應:把示範對話紀錄算成 `conversation.*` 的結果(真主機由主機服務算)。
enum DemoConversationWire {
    /// 預覽:最後一則可讀訊息的文字與時間;版本是位元組數,與帶來的相同就沒變。
    static func preview(key: String, path: String, lines: [String], knownVersion: String?) -> HostServiceProtocol.ConversationPreview {
        let version = "demo:\(lines.reduce(0) { $0 + $1.utf8.count + 1 })"
        if knownVersion == version { return .init(key: key, change: .unchanged, version: version) }
        let messages = parsedMessages(in: lines, path: path)
        guard let preview = Conversation.preview(of: messages) else { return .init(key: key, change: .whole, version: version) }
        return .init(
            key: key, change: .whole, version: version, text: preview.text, date: preview.date.map(ConversationTimestamp.string(from:)),
            isFromUser: preview.isFromUser)
    }

    /// 離開期間:`since` 之後(含 `until` 以前)Agent 回覆過的輪數與工作分鐘。
    static func away(path: String, lines: [String], since: Date, until: Date?) -> (turns: Int, workMinutes: Int) {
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
        for message in parsedMessages(in: lines, path: path) {
            guard let date = message.date, date > since, until.map({ date <= $0 }) ?? true else { continue }
            if message.role == .user { closeTurn() }
            dates.append(date)
            if message.role == .assistant, message.parts.contains(where: { if case .text = $0 { true } else { false } }) { hasReply = true }
        }
        closeTurn()
        return (turns, Int((seconds / 60).rounded()))
    }

    /// 父紀錄裡的委派訊息(JSON 文字):委派呼叫、工具結果與任務通知。
    static func delegationMessages(lines: [String]) -> [String] {
        lines.flatMap(ClaudeTranscriptParser.messages(in:)).compactMap { message in
            let parts = message.parts.filter(isDelegationPart(_:))
            guard !parts.isEmpty else { return nil }
            return ConversationMessageEncoder.encode(
                TranscriptMessage(id: message.id, role: message.role, date: message.date, isSidechain: message.isSidechain, parts: parts))
        }
    }

    private static func isDelegationPart(_ part: TranscriptPart) -> Bool {
        switch part {
        case .delegation, .toolResult, .taskNotification, .handBack: true
        default: false
        }
    }

    // MARK: - 對話頁

    /// 示範對話紀錄的行換成訊息:Antigravity 是 Demo 自己的 step 行,其餘是 Claude Code 格式(示範內容,不是主機上的真檔案)。
    static func parsedMessages(in lines: [String], path: String) -> [TranscriptMessage] {
        if DemoAntigravity.isTranscript(path: path) { return lines.flatMap(DemoAntigravity.messages(in:)) }
        return lines.flatMap(ClaudeTranscriptParser.messages(in:))
    }

    private static func metadata(in lines: [String], path: String) -> TranscriptMetadata {
        DemoAntigravity.isTranscript(path: path) ? DemoAntigravity.metadata(in: lines) : TranscriptMetadata.latest(in: lines)
    }

    /// 位置標記(只在 Demo 內部用):已讀到第幾行。
    private static func marker(at lineCount: Int) -> String { "demo:\(lineCount)" }

    private static func lineCount(in cursor: String?) -> Int? {
        guard let cursor, cursor.hasPrefix("demo:") else { return nil }
        return Int(cursor.dropFirst("demo:".count))
    }

    /// `conversation.open` 的頁:沒有(或對不上的)游標是最後 `limit` 行的快照,有游標是之後新增的行。
    static func openPage(path: String, lines: [String], limit: Int, cursor: String?) -> HostServiceProtocol.ConversationPage {
        if let consumed = lineCount(in: cursor), consumed >= 0, consumed <= lines.count {
            return page(path: path, reset: false, lines: Array(lines[consumed...]), allLines: lines, olderStart: 0)
        }
        let start = max(0, lines.count - max(limit, 1))
        return page(path: path, reset: true, lines: Array(lines[start...]), allLines: lines, olderStart: start)
    }

    /// `conversation.older` 的頁:游標之前的 `limit` 行;游標看不懂回 `nil`。
    static func olderPage(path: String, lines: [String], cursor: String, limit: Int) -> HostServiceProtocol.ConversationPage? {
        guard let end = lineCount(in: cursor), end > 0, end <= lines.count else { return nil }
        let start = max(0, end - max(limit, 1))
        let messages = parsedMessages(in: Array(lines[start..<end]), path: path).map(ConversationMessageEncoder.encode)
        return HostServiceProtocol.ConversationPage(reset: false, messages: messages, olderCursor: start > 0 ? marker(at: start) : nil)
    }

    private static func page(
        path: String, reset: Bool, lines: [String], allLines: [String], olderStart: Int
    ) -> HostServiceProtocol.ConversationPage {
        let messages = parsedMessages(in: lines, path: path).map(ConversationMessageEncoder.encode)
        var page = HostServiceProtocol.ConversationPage(
            reset: reset, messages: messages, cursor: marker(at: allLines.count), olderCursor: olderStart > 0 ? marker(at: olderStart) : nil)
        guard reset || !messages.isEmpty else { return page }
        let latest = metadata(in: allLines, path: path)
        page.metadata = HostServiceProtocol.ConversationMetadata(model: latest.model, effort: latest.effort)
        let context = latest.contextTokens.map {
            HostServiceProtocol.TranscriptContext(tokens: $0, limit: ContextWindowCatalog.limit(forModel: latest.model, tokens: $0))
        }
        page.progress = HostServiceProtocol.ConversationProgress(context: context, permissionMode: latest.permissionMode)
        return page
    }
}
