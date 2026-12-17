import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 事件日誌的訊息 JSON 換成 `TranscriptMessage`(#762):每種片段、與共用案例和測試替身(`HostSideClaudeTranscript`)逐則一致。
@Suite("事件日誌訊息解碼")
struct JournalMessageDecoderTests {
    private static func decode(_ json: String) -> TranscriptMessage? { JournalMessageDecoder.decode(json) }

    @Test("文字訊息:id、角色、UTC 毫秒時間、sidechain 旗標")
    func decodesEnvelope() throws {
        let message = try #require(Self.decode(
            #"{"id":"m1","role":"assistant","date":"2026-11-13T23:55:45.792Z","isSidechain":true,"parts":[{"type":"text","text":"你好"}]}"#))

        #expect(message.id == "m1")
        #expect(message.role == .assistant)
        #expect(message.isSidechain)
        #expect(message.parts == [.text("你好")])
        #expect(abs(try #require(message.date).timeIntervalSince1970 - 1_794_614_145.792) < 0.001)
    }

    @Test("沒有 date 或看不懂的 date:不帶日期;沒寫 isSidechain 視為否")
    func missingOptionalFields() throws {
        let noDate = try #require(Self.decode(#"{"id":"a","role":"user","parts":[]}"#))
        let badDate = try #require(Self.decode(#"{"id":"b","role":"user","date":"昨天","parts":[]}"#))

        #expect(noDate.date == nil)
        #expect(badDate.date == nil)
        #expect(!noDate.isSidechain)
    }

    @Test("缺 id、缺 role、不是物件:略過")
    func invalidMessagesAreSkipped() {
        #expect(Self.decode(#"{"role":"user","parts":[]}"#) == nil)
        #expect(Self.decode(#"{"id":"a","parts":[]}"#) == nil)
        #expect(Self.decode(#"{"id":"a","role":"robot","parts":[]}"#) == nil)
        #expect(Self.decode("[1,2]") == nil)
        #expect(Self.decode("壞掉") == nil)
    }

    @Test("各種片段", arguments: [
        (#"{"type":"thinking","text":"想"}"#, TranscriptPart.thinking("想")),
        (#"{"type":"toolCall","id":"t1","name":"Bash","input":"ls","path":"/a"}"#, .toolCall(id: "t1", name: "Bash", input: "ls", path: "/a")),
        (#"{"type":"toolCall","name":"Bash","input":"ls"}"#, .toolCall(id: nil, name: "Bash", input: "ls", path: nil)),
        (#"{"type":"toolResult","callId":"t1","text":"ok","isError":true}"#, .toolResult(callID: "t1", text: "ok", isError: true)),
        (#"{"type":"toolResult","text":"ok","isError":false}"#, .toolResult(callID: nil, text: "ok", isError: false)),
        (#"{"type":"skill","name":"tdd"}"#, .skill(name: "tdd")),
        (#"{"type":"note","text":"註記"}"#, .note("註記")),
        (#"{"type":"interruption","kind":"stopped"}"#, .interruption(.stopped)),
        (#"{"type":"interruption","kind":"toolNotRun"}"#, .interruption(.toolNotRun)),
        (#"{"type":"images","count":2}"#, .images(2)),
        (#"{"type":"handBack","from":"helper","report":"報告"}"#, .handBack(from: "helper", report: "報告")),
        (#"{"type":"shellInput","command":"ls"}"#, .shellInput("ls")),
        (#"{"type":"shellOutput","stdout":"a","stderr":"b","isTruncated":true}"#,
         .shellOutput(ShellOutput(stdout: "a", stderr: "b", isTruncated: true))),
        (#"{"type":"delegation","kind":"subagent","callId":"c","title":"T","detail":"D","agentType":"general","model":"m","isBackground":true}"#,
         .delegation(DelegationCall(kind: .subagent, callID: "c", title: "T", detail: "D", agentType: "general", model: "m", isBackground: true))),
        (#"{"type":"delegation","kind":"workflow","isBackground":false}"#,
         .delegation(DelegationCall(kind: .workflow, callID: nil, title: nil))),
        (#"{"type":"taskNotification","taskId":"k","callId":"c","status":"completed","summary":"s","result":"r","tokens":5,"toolUses":2,"durationMs":9}"#,
         .taskNotification(TaskNotification(taskID: "k", callID: "c", status: "completed", summary: "s", result: "r", tokens: 5, toolUses: 2, durationMs: 9))),
        (#"{"type":"agentFile","origin":"created","path":"/a.txt","byteCount":16,"snapshot":{"kind":"content","text":"x","isTruncated":false}}"#,
         .agentFile(AgentFileReference(origin: .created, path: "/a.txt", snapshot: .content("x", isTruncated: false), byteCount: 16))),
        (#"{"type":"agentFile","origin":"readImage","path":"","mediaType":"image/png","pixelSize":{"width":16,"height":8}}"#,
         .agentFile(AgentFileReference(origin: .readImage, path: "", mediaType: "image/png", pixelSize: ImagePixelSize(width: 16, height: 8)))),
        (#"{"type":"agentFile","origin":"edited","path":"/a","snapshot":{"kind":"edit","addedLines":1,"removedLines":1,"isTruncated":false,"hunks":[{"oldStart":1,"oldLines":2,"newStart":1,"newLines":2,"lines":[" a","-b"]}]}}"#,
         .agentFile(AgentFileReference(origin: .edited, path: "/a", snapshot: .edit(AgentFileEdit(
             hunks: [AgentFileHunk(oldStart: 1, oldLines: 2, newStart: 1, newLines: 2, lines: [" a", "-b"])], addedLines: 1, removedLines: 1))))),
    ] as [(String, TranscriptPart)])
    func decodesPart(partJSON: String, expected: TranscriptPart) throws {
        let message = try #require(Self.decode(#"{"id":"m","role":"assistant","parts":[\#(partJSON)]}"#))

        #expect(message.parts == [expected])
    }

    @Test("認不得的片段保留原文成註記,其餘片段照常")
    func unrecognizedPartKeepsRaw() throws {
        let message = try #require(Self.decode(#"{"id":"m","role":"assistant","parts":[{"type":"text","text":"a"},{"type":"unrecognized","raw":"{\"x\":1}"},{"type":"future","foo":1}]}"#))

        #expect(message.parts.first == .text("a"))
        #expect(message.parts.contains(.note(#"{"x":1}"#)))
        #expect(message.parts.count == 3)
    }

    @Test("共用案例:Claude 的每則期望訊息解出來,和測試替身扮演主機的解析結果相同(認不得的片段除外;替身與主機服務的一致性守門)")
    func hostStandInMatchesSharedCases() throws {
        let cases = try Self.sharedCases(file: "claude-transcript-cases.json")
        var compared = 0
        for sharedCase in cases {
            let expectedMessages = sharedCase.messages
            if expectedMessages.contains(where: { $0.contains("\"unrecognized\"") }) { continue }
            let decoded = expectedMessages.compactMap(Self.decode).map(Self.withoutDisplayFields)
            // 案例的語意是「依序整批解析」(跨行併入圖片來源註記、只留目前分支,purrdr.host#213、#201)。
            let parsed = HostSideClaudeTranscript.messages(inBatch: sharedCase.lines).map(Self.withoutDisplayFields)
            #expect(decoded == parsed, "案例:\(sharedCase.name)")
            #expect(decoded.count == expectedMessages.count, "有訊息沒解出來:\(sharedCase.name)")
            compared += expectedMessages.count
        }
        #expect(compared > 40, "比對的訊息太少,路徑或篩選可能錯了")
    }

    @Test("共用案例:所有 Agent 的期望訊息都解得出來")
    func decodesEveryAgentCase() throws {
        for file in ["claude-transcript-cases.json", "agent-transcript-cases.json"] {
            for sharedCase in try Self.sharedCases(file: file) {
                #expect(sharedCase.messages.compactMap(Self.decode).count == sharedCase.messages.count, "\(file):\(sharedCase.name)")
            }
        }
    }

    /// 上傳清單、工具顯示名稱、模型顯示名稱各有自己的共用案例(`HostDisplayFieldsSharedCasesTests`),這裡的訊息案例不含它們,比對前兩邊都拿掉。
    static func withoutDisplayFields(_ message: TranscriptMessage) -> TranscriptMessage {
        var message = message
        message.uploads = nil
        message.parts = message.parts.map { part in
            switch part {
            case .toolCall(let id, let name, let input, let path, _): .toolCall(id: id, name: name, input: input, path: path)
            case .delegation(var call): { call.modelDisplay = nil; return .delegation(call) }()
            default: part
            }
        }
        return message
    }

    struct SharedCase {
        var name: String
        var lines: [String]
        var messages: [String]
    }

    static func sharedCases(file: String) throws -> [SharedCase] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/\(file)")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]])
        return try cases.map { object in
            let messages = try (object["messages"] as? [Any] ?? []).map { message in
                String(decoding: try JSONSerialization.data(withJSONObject: message, options: [.sortedKeys]), as: UTF8.self)
            }
            return SharedCase(name: object["name"] as? String ?? "", lines: object["lines"] as? [String] ?? [], messages: messages)
        }
    }
}
