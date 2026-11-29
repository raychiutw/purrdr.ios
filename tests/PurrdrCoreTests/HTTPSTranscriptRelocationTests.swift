import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 主機服務只讓同一條連線定位過的對話紀錄被讀(`transcript_not_allowed`)。app 從背景回來、心跳逾時後重新連線，
/// 聊天拿著舊連線定位到的路徑接著讀會被拒;要先以原本的 session 重新定位、再讀一次，聊天不能卡在「無法更新對話」。
@Suite("HTTPS 重新連線後重新定位對話紀錄")
struct HTTPSTranscriptRelocationTests {
    static let sessionID = "00000000-0000-0000-0000-000000000001"
    static let path = "/Users/demo/.claude/projects/-Users-demo-Projects-garden-journal/\(sessionID).jsonl"
    static let located = #"{"type":"transcript.locate.result","path":"\#(path)","size":140}"#
    static let window = #"{"type":"transcript.window.result","start":100,"end":130,"records":[{"length":20,"text":"{\"n\":1}"},{"length":8,"text":"{\"n\":2}"}]}"#
    static let follow = #"{"type":"transcript.follow.result","size":140,"start":130,"records":[{"length":9,"text":"{\"n\":3}"}]}"#

    private static func start(locatedTo locatedPath: String = path) async throws -> FakeHostService {
        try await FakeHostService.start(.init(
            transcriptReplies: [
                "transcript.locate": #"{"type":"transcript.locate.result","path":"\#(locatedPath)","size":140}"#,
                "transcript.window": window,
                "transcript.follow": follow,
            ],
            enforcesLocatedPaths: true))
    }

    private static func connection(to service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    /// 切斷連線並等連線層發現(事件串流結束是同步點，#324),之後的操作走新的連線。
    private static func dropAndWait(_ service: FakeHostService, _ connection: HTTPSHostConnection) async throws {
        let events = try await HerdrClient(connection: connection).subscribe([])
        await service.dropConnections()
        do { for try await _ in events {} } catch {}
    }

    @Test("讀視窗：斷線重連後先以原本的 session 重新定位，再讀一次")
    func windowAfterReconnectRelocates() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let connection = Self.connection(to: service)
        let reader = TranscriptReader(connection: connection)
        let file = try await reader.locate(sessionID: Self.sessionID, cwd: "/Users/demo/Projects/garden-journal")
        _ = try await reader.window(path: file.path, endingAt: file.size, lines: 40)

        try await Self.dropAndWait(service, connection)
        let chunk = try await reader.window(path: file.path, endingAt: file.size, lines: 40)

        #expect(chunk == TranscriptChunk(start: 100, end: 130, lines: [#"{"n":1}"#, #"{"n":2}"#]))
        let locates = service.messages(ofType: "transcript.locate")
        #expect(locates.count == 2)
        #expect((locates.last?["session"] as? [String: Any])?["value"] as? String == Self.sessionID)
    }

    @Test("讀尾端(聊天每輪接著讀):斷線重連後重新定位再讀，不丟讀取失敗")
    func tailAfterReconnectRelocates() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let connection = Self.connection(to: service)
        let reader = TranscriptReader(connection: connection)
        let file = try await reader.locate(sessionID: Self.sessionID, cwd: "/Users/demo/Projects/garden-journal")
        _ = try await reader.window(path: file.path, endingAt: file.size, lines: 40)

        try await Self.dropAndWait(service, connection)
        let tail = try await reader.tail(path: file.path, from: 130)

        #expect(tail == .appended(TranscriptChunk(start: 130, end: 140, lines: [#"{"n":3}"#])))
        #expect(service.messages(ofType: "transcript.locate").count == 2)
    }

    @Test("追蹤：斷線重連後開始追蹤先重新定位，串流照常送出新內容")
    func followAfterReconnectRelocates() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }
        let connection = Self.connection(to: service)
        let reader = TranscriptReader(connection: connection)
        let file = try await reader.locate(sessionID: Self.sessionID, cwd: "/Users/demo/Projects/garden-journal")
        _ = try await reader.window(path: file.path, endingAt: file.size, lines: 40)

        try await Self.dropAndWait(service, connection)
        let pace = TranscriptFollowPace(interval: .seconds(2), sleep: Sleeping.task)
        var events = await reader.followTranscript(path: file.path, from: 130, pace: pace).makeAsyncIterator()
        let first = try await events.next()

        #expect(first == .appended(TranscriptChunk(start: 130, end: 140, lines: [#"{"n":3}"#])))
        #expect(service.messages(ofType: "transcript.locate").count == 2)
    }

    @Test("重新定位後 session 換到另一個檔：當作檔案不在，讓聊天重新定位、讀新檔")
    func relocatedToAnotherFileIsAbsent() async throws {
        let other = "/Users/demo/.claude/projects/-Users-demo-Projects-garden-journal/other.jsonl"
        let service = try await FakeHostService.start(.init(
            transcriptReplies: ["transcript.window": Self.window],
            queuedTranscriptReplies: ["transcript.locate": [Self.located, #"{"type":"transcript.locate.result","path":"\#(other)","size":10}"#]],
            enforcesLocatedPaths: true))
        defer { Task { await service.stop() } }
        let connection = Self.connection(to: service)
        let reader = TranscriptReader(connection: connection)
        let file = try await reader.locate(sessionID: Self.sessionID, cwd: "/Users/demo/Projects/garden-journal")

        try await Self.dropAndWait(service, connection)
        await #expect(throws: TranscriptReadError.absent) {
            _ = try await reader.window(path: file.path, endingAt: file.size, lines: 40)
        }
    }
}
