import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 上層用的 `HerdrClient`／`TranscriptReader` 經主機連線的型別化操作(#595),換成記憶體傳輸(#776):
/// 連線是真的 `HTTPSHostConnection`,主機端是 `InMemoryHostService`,斷言看主機收到的協定訊息。
@Suite("上層呼叫端改用型別化操作")
struct TypedCallerMigrationTests {
    static let sessionID = "00000000-0000-0000-0000-000000000001"
    static let path = "/Users/demo/.claude/projects/-Users-demo-p/00000000-0000-0000-0000-000000000001.jsonl"

    private static func connection(over service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    @Test("HerdrClient 讀 snapshot 經 agents.list")
    func snapshot() async throws {
        let service = InMemoryHostService { message in
            guard case .agentsList(let request) = message else { return [] }
            return [.agentsListResult(.init(requestId: request.requestId, workspaces: [], agents: []))]
        }

        let snapshot = try await HerdrClient(connection: Self.connection(over: service)).snapshot()

        #expect(snapshot.agents.isEmpty)
        #expect(snapshot.workspaces.isEmpty)
        guard case .agentsList = service.requests.first else {
            Issue.record("預期送出 agents.list,實際是 \(service.requests)")
            return
        }
    }

    @Test("HerdrClient 送鍵與送文字帶 pane_id 與 expected_session")
    func sends() async throws {
        let service = InMemoryHostService { message in
            switch message {
            case .paneSendKeys(let request): [.paneSendKeysResult(.init(requestId: request.requestId))]
            case .paneSendText(let request): [.paneSendTextResult(.init(requestId: request.requestId))]
            default: []
            }
        }
        let client = HerdrClient(connection: Self.connection(over: service))

        try await client.sendKeys(paneID: "w1:p1", keys: ["enter"], expecting: SendExpectation(session: "s1"))
        try await client.sendText(paneID: "w1:p1", text: "hi")

        try #require(service.requests.count == 2)
        guard case .paneSendKeys(let keys) = try service.requests.element(at: 0), case .paneSendText(let text) = try service.requests.element(at: 1) else {
            Issue.record("預期依序送出 pane.send_keys、pane.send_text,實際是 \(service.requests)")
            return
        }
        #expect(keys.paneId == "w1:p1")
        #expect(keys.keys == ["enter"])
        #expect(keys.expectedSession == "s1")
        #expect(text.paneId == "w1:p1")
        #expect(text.text == "hi")
    }

    @Test("HerdrClient 讀畫面:ansi 格式與行數交給主機,回傳主機給的畫面")
    func readPane() async throws {
        let service = InMemoryHostService { message in
            guard case .paneRead(let request) = message else { return [] }
            return [.paneReadResult(.init(requestId: request.requestId, text: "hello", screen: "hello", truncated: false))]
        }

        let screen = try await HerdrClient(connection: Self.connection(over: service)).readPane(paneID: "w1:p1", lines: 20, format: .ansi)

        #expect(screen == "hello")
        guard case .paneRead(let request) = service.requests.first else {
            Issue.record("預期送出 pane.read")
            return
        }
        #expect(request.paneId == "w1:p1")
        #expect(request.format == .ansi)
        #expect(request.lines == 20)
    }

    @Test("讀不折行的畫面文字:跟主機要 recent_unwrapped 來源、純文字(#1745)")
    func readUnwrappedScreen() async throws {
        let service = InMemoryHostService { message in
            guard case .paneRead(let request) = message else { return [] }
            return [.paneReadResult(.init(requestId: request.requestId, text: "one line", screen: "x", truncated: false))]
        }

        let text = try await PaneTerminalClient(connection: Self.connection(over: service)).readScreenText(paneID: "w1:p1", lines: 2000)

        #expect(text == "one line")
        guard case .paneRead(let request) = service.requests.first else {
            Issue.record("預期送出 pane.read")
            return
        }
        #expect(request.source == .recentUnwrapped)
        #expect(request.format == nil)
    }

    @Test("TranscriptReader 定位與讀視窗經 transcript.locate 與 transcript.window")
    func transcripts() async throws {
        let service = InMemoryHostService { message in
            switch message {
            case .transcriptLocate(let request):
                [.transcriptLocateResult(.init(requestId: request.requestId, path: Self.path, size: 3))]
            case .transcriptWindow(let request):
                [.transcriptWindowResult(.init(requestId: request.requestId, start: 0, end: 3, records: [.init(length: 2, text: "{}")]))]
            default: []
            }
        }
        let reader = TranscriptReader(connection: Self.connection(over: service))

        let file = try await reader.locate(sessionID: Self.sessionID, cwd: "/Users/demo/p")
        let chunk = try await reader.window(path: file.path, endingAt: 3, lines: 5, maxBytes: 64)

        #expect(file == TranscriptFile(path: Self.path, size: 3))
        #expect(chunk.lines == ["{}"])
        guard case .transcriptWindow(let window) = service.requests.last else {
            Issue.record("預期最後送出 transcript.window")
            return
        }
        #expect(window.path == Self.path)
        #expect(window.end == 3)
        #expect(window.lines == 5)
        #expect(window.maxBytes == 64)
    }
}
