import Foundation
import PurrdrCore
import Testing

/// 共用案例的一致性(#782):主機服務對每個案例給出的訊息,和 Swift 解析器逐則相同,才能刪 Swift 解析器。
@Suite("共用案例:主機服務與 Swift 解析器一致", .timeLimit(.minutes(1)))
struct SharedTranscriptCasesParityTests {
    private static let dialectsByAgent: [String: TranscriptDialect] = [
        "claude": .claude, "codex": .codex, "grok": .grok, "antigravity": .antigravity, "pi-journal": .piJournal,
    ]

    /// 兩邊都有的案例(沒標只適用主機服務)的不一致清單。
    private static func mismatches(file: String) throws -> (compared: Int, differences: [String]) {
        let cases = try Self.cases(file: file)
        var compared = 0
        var differences: [String] = []
        for object in cases {
            if let only = object["only"] as? [String], !only.contains("app") { continue }
            let name = object["name"] as? String ?? ""
            let agent = object["agent"] as? String ?? "claude"
            let dialect = try #require(dialectsByAgent[agent], "不認得的方言:\(agent)")
            let lines = object["lines"] as? [String] ?? []
            let expected = try (object["messages"] as? [Any] ?? []).map { message -> TranscriptMessage in
                let json = String(decoding: try JSONSerialization.data(withJSONObject: message, options: [.sortedKeys]), as: UTF8.self)
                return try #require(JournalMessageDecoder.decode(json), "主機服務的訊息解不出來:\(name)")
            }
            let parsed = lines.flatMap(dialect.messages(in:))
            compared += 1
            if !agree(parsed, expected) { differences.append("\(file):\(name)") }
        }
        return (compared, differences)
    }

    /// 日期以毫秒為單位比較(主機服務傳的是毫秒精度的 RFC 3339 字串,Swift 解析器內部是浮點秒數)。
    private static func agree(_ parsed: [TranscriptMessage], _ expected: [TranscriptMessage]) -> Bool {
        guard parsed.count == expected.count else { return false }
        return zip(parsed, expected).allSatisfy { parsedMessage, expectedMessage in
            let sameDate = switch (parsedMessage.date, expectedMessage.date) {
            case (nil, nil): true
            case let (parsedDate?, expectedDate?): abs(parsedDate.timeIntervalSince(expectedDate)) < 0.001
            default: false
            }
            var parsedWithoutDate = parsedMessage
            parsedWithoutDate.date = nil
            var expectedWithoutDate = expectedMessage
            expectedWithoutDate.date = nil
            return sameDate && parsedWithoutDate == expectedWithoutDate
        }
    }

    @Test("Claude 案例全部一致")
    func claudeCasesAgree() throws {
        let result = try Self.mismatches(file: "claude-transcript-cases.json")

        #expect(result.compared >= 30, "比對的案例太少,路徑或篩選可能錯了")
        #expect(result.differences.isEmpty, "不一致:\(result.differences)")
    }

    @Test("其餘 Agent(Codex、Grok、Antigravity、Pi)案例全部一致")
    func otherAgentCasesAgree() throws {
        let result = try Self.mismatches(file: "agent-transcript-cases.json")

        #expect(result.compared >= 35, "比對的案例太少,路徑或篩選可能錯了")
        #expect(result.differences.isEmpty, "不一致:\(result.differences)")
    }

    @Test("只有主機服務有的案例:每個認不得的項目都成為一列可展開的原文,前後文字照常")
    func unrecognizedItemsKeepRawAsNoteRows() throws {
        var checked = 0
        for file in ["claude-transcript-cases.json", "agent-transcript-cases.json"] {
            for object in try Self.cases(file: file) where (object["only"] as? [String]) == ["host-service"] {
                let name = object["name"] as? String ?? ""
                let messages = try (object["messages"] as? [Any] ?? []).map { message -> TranscriptMessage in
                    let json = String(decoding: try JSONSerialization.data(withJSONObject: message, options: [.sortedKeys]), as: UTF8.self)
                    return try #require(JournalMessageDecoder.decode(json), "解不出來:\(name)")
                }
                let rawTexts = (object["messages"] as? [[String: Any]] ?? []).flatMap { message in
                    (message["parts"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "unrecognized" ? $0["raw"] as? String : nil }
                }
                let noteTexts = Conversation.items(from: messages, showSidechain: true).compactMap { item -> String? in
                    if case .note(let note) = item { note.text } else { nil }
                }
                #expect(!rawTexts.isEmpty, "案例沒有認不得的項目:\(name)")
                for raw in rawTexts {
                    #expect(noteTexts.contains(raw), "原文沒有成為註記列:\(name)")
                    checked += 1
                }
            }
        }
        #expect(checked >= 6, "比對的項目太少,路徑或篩選可能錯了")
    }

    private static func cases(file: String) throws -> [[String: Any]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/\(file)")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(root["cases"] as? [[String: Any]])
    }
}
