import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// HTTPS 的 Pane 終端機(#61):主機服務轉接 `herdr terminal session control` 的 NDJSON。
/// 經真正的 WebSocket(URLSession)連假的主機服務，從 `PaneTerminalClient` 這一端驗證，並與 SSH 路線解出的事件比對。
@Suite("HTTPS Pane 終端機")
struct HTTPSPaneTerminalTests {
    private static func client(_ service: FakeHostService, token: String = "token-ok") -> PaneTerminalClient {
        // 操作期限用永遠不到的計時(#933):這些測試守的是畫面內容，不是期限;真的 20 秒期限在 runner 忙到
        // 整個行程停頓時會先到，讓開啟丟出 deadlineExceeded。期限本身由 HTTPSHostConnectionTests 的 deadline 守。
        PaneTerminalClient(connection: HTTPSHostConnection(address: service.address, deviceToken: { token }, sleep: RecordingSleeper().sleep))
    }

    private static func collect(_ connection: PaneTerminalConnection) async -> [PaneTerminalEvent] {
        var events: [PaneTerminalEvent] = []
        for await event in connection.events { events.append(event) }
        return events
    }

    /// 同一份錄製檔經 SSH 路線(假主機回放 stdout)解出的事件。
    private static func sshEvents(_ fixture: String) async throws -> [PaneTerminalEvent] {
        let host = FakeHost()
        await host.expect(HerdrCommand.terminalSessionControl(target: "w1:p1", columns: 40, rows: 12), reply: FakeReply(keepsOpen: true))
        let connection = try await PaneTerminalClient(channel: host).control(target: "w1:p1", columns: 40, rows: 12)
        for line in Fixtures.sessionControlLines(fixture) {
            await host.send(.stdout(line + [0x0A]), toExecution: 0)
        }
        await host.finish(execution: 0)
        return await collect(connection)
    }

    @Test("錄製的畫面經主機服務轉接後，與 SSH 路線解出的事件相同;release 後收到 detached")
    func framesMatchSSHRoute() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }

        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)
        await connection.release()
        let events = await Self.collect(connection)

        #expect(events == (try await Self.sshEvents("01-handshake-echo-release.stdout.ndjson")))
        #expect(events.count == 4)
        let open = try #require(service.messages(ofType: "pane.terminal.open").first)
        #expect(open["target"] as? String == "w1:p1")
        #expect(open["columns"] as? Int == 40)
        #expect(open["rows"] as? Int == 12)
        #expect(open["takeover"] as? Bool != true)
        #expect(connection.isViewOnly == false)
    }

    @Test("輸入、resize、捲動與 release 以主機服務協定送出，帶開啟請求的串流識別碼")
    func inputsUseHostServiceMessages() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)

        try await connection.send(bytes: Data([0x15]))
        try await connection.send(.resize(columns: 60, rows: 15))
        try await connection.send(.scroll(.down, lines: 2, column: 3, row: 4))
        try await connection.send(.scroll(.up, lines: 24, column: 0, row: 0, source: .pageKey))
        await connection.release()
        _ = await Self.collect(connection)

        let streamID = try #require(service.messages(ofType: "pane.terminal.open").first?["request_id"] as? String)
        #expect(Self.sent(service, "pane.terminal.input") == [
            Self.object(#"{"type":"pane.terminal.input","stream_id":"\#(streamID)","bytes":"FQ=="}"#),
        ])
        #expect(Self.sent(service, "pane.terminal.resize") == [
            Self.object(#"{"type":"pane.terminal.resize","stream_id":"\#(streamID)","columns":60,"rows":15}"#),
        ])
        #expect(Self.sent(service, "pane.terminal.scroll") == [
            Self.object(#"{"type":"pane.terminal.scroll","stream_id":"\#(streamID)","direction":"down","lines":2,"column":3,"row":4}"#),
            Self.object(#"{"type":"pane.terminal.scroll","stream_id":"\#(streamID)","direction":"up","lines":24,"column":0,"row":0,"source":"page_key"}"#),
        ])
        #expect(Self.sent(service, "pane.terminal.close") == [
            Self.object(#"{"type":"pane.terminal.close","stream_id":"\#(streamID)"}"#),
        ])
    }

    /// 假主機服務收到的 `type` 訊息(比對用 NSDictionary)。
    private static func sent(_ service: FakeHostService, _ type: String) -> [NSDictionary] {
        service.messages(ofType: type).map { NSDictionary(dictionary: $0) }
    }

    private static func object(_ json: String) -> NSDictionary {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? NSDictionary ?? [:]
    }

    @Test("接管時帶 takeover")
    func takeover() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }

        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12, takeover: true)
        await connection.release()

        #expect(service.messages(ofType: "pane.terminal.open").first?["takeover"] as? Bool == true)
    }

    @Test("herdr 結束的原因與沒有 terminal.closed 的斷線，分類與 SSH 路線相同", arguments: [
        "13-not-found-control.stdout.ndjson", "14-exited-control.stdout.ndjson", "06-takeover-B.stdout.ndjson",
        "06-takeover-A.stdout.ndjson", "11-oversize-input-disconnect.stdout.ndjson",
    ])
    func endingsMatchSSHRoute(fixture: String) async throws {
        let service = try await FakeHostService.start(.init(paneTerminalReply: .replay(fixture)))
        defer { Task { await service.stop() } }

        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)

        #expect(await Self.collect(connection) == (try await Self.sshEvents(fixture)))
    }

    @Test("herdr 沒跑起來：失敗並帶 exit code 與 stderr")
    func herdrFailure() async throws {
        let service = try await FakeHostService.start(.init(paneTerminalReply: .failed(exitCode: 3, message: "herdr: cannot connect")))
        defer { Task { await service.stop() } }

        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)

        #expect(await Self.collect(connection) == [.failed(.unknown, exitCode: 3, message: "herdr: cannot connect")])
    }

    @Test("herdr 沒裝:主機給的 code 是 herdr_not_installed,app 不看 stderr 文字")
    func herdrMissingUsesHostCode() async throws {
        let service = try await FakeHostService.start(.init(paneTerminalReply: .failed(exitCode: 127, message: "完全不同的文字")))
        defer { Task { await service.stop() } }
        // 文字不含 command not found,所以替身主機分類成 unknown;下面改由主機直接給 code。
        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)
        #expect(await Self.collect(connection) == [.failed(.unknown, exitCode: 127, message: "完全不同的文字")])

        let missing = try await FakeHostService.start(.init(paneTerminalReply: .failed(exitCode: 127, message: "sh: herdr: command not found")))
        defer { Task { await missing.stop() } }
        let second = try await Self.client(missing).control(target: "w1:p1", columns: 40, rows: 12)
        #expect(await Self.collect(second) == [.failed(.herdrNotInstalled, exitCode: 127, message: "sh: herdr: command not found")])
    }

    @Test("舊版主機沒宣告 pane_terminal_close_codes:不退回比對文字,是 hostUpdateRequired")
    func oldHostRequiresUpdate() async throws {
        var settings = FakeHostService.Settings(paneTerminalReply: .failed(exitCode: 127, message: "sh: herdr: command not found"))
        settings.features = ["terminal_replay"]
        settings.sendsCloseCodes = false
        let service = try await FakeHostService.start(settings)
        defer { Task { await service.stop() } }

        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)

        #expect(await Self.collect(connection) == [.failed(.hostUpdateRequired, exitCode: 127, message: "sh: herdr: command not found")])
    }

    @Test("舊版主機沒宣告 pane_terminal_close_codes:自己 release 後主機關閉,仍是 detached(不是請使用者更新)")
    func oldHostReleaseEndsAsDetached() async throws {
        var settings = FakeHostService.Settings()
        settings.features = ["terminal_replay"]
        settings.sendsCloseCodes = false
        let service = try await FakeHostService.start(settings)
        defer { Task { await service.stop() } }

        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)
        await connection.release()
        let events = await Self.collect(connection)

        #expect(events.last == .closed(.detached))
    }

    @Test("宣告了能力卻沒給 code:當 unknown(不是請使用者更新)")
    func advertisedButMissingCodeIsUnknown() async throws {
        var settings = FakeHostService.Settings(paneTerminalReply: .failed(exitCode: 127, message: "sh: herdr: command not found"))
        settings.features = ["pane_terminal_close_codes"]
        settings.sendsCloseCodes = false
        let service = try await FakeHostService.start(settings)
        defer { Task { await service.stop() } }

        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)

        #expect(await Self.collect(connection) == [.failed(.unknown, exitCode: 127, message: "sh: herdr: command not found")])
    }

    @Test("唯讀裝置：連線標示只能看，仍收得到畫面")
    func readOnlyDeviceWatchesOnly() async throws {
        let service = try await FakeHostService.start(.init(readOnlyTokens: ["token-ok"]))
        defer { Task { await service.stop() } }

        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)
        await connection.release()
        let events = await Self.collect(connection)

        #expect(connection.isViewOnly)
        #expect(events.contains { if case .frame = $0 { true } else { false } })
    }

    @Test("WSS 斷線：Pane 終端機以 disconnected 結束(可以重新連線)")
    func droppedConnectionDisconnects() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)

        await service.dropConnections()
        let events = await Self.collect(connection)

        #expect(events.last == .disconnected)
    }

    @Test("Agent 列表與 Pane 終端機共用同一條 WSS")
    func sharesOneConnection() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }, sleep: RecordingSleeper().sleep)

        _ = try await HerdrClient(connection: connection).snapshot()
        let terminal = try await PaneTerminalClient(connection: connection).control(target: "w1:p1", columns: 40, rows: 12)
        await terminal.release()
        _ = await Self.collect(terminal)

        #expect(service.log.connections == 1)
    }

    // MARK: - 重播(#902)

    private static func replayService(_ configure: (inout FakeHostService.Settings) -> Void) async throws -> FakeHostService {
        var settings = FakeHostService.Settings()
        settings.features = ["terminal_replay"]
        configure(&settings)
        return try await FakeHostService.start(settings)
    }

    @Test("主機認得 terminal_replay 時,重播的分塊依序串成一份 bytes,帶開啟串流時的 target")
    func replayAssemblesChunks() async throws {
        let service = try await Self.replayService {
            $0.terminalReplayChunks = [Data("hello\r\n".utf8), Data("world".utf8)]
        }
        defer { Task { await service.stop() } }
        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)

        #expect(connection.supportsReplay)
        let replay = try #require(try await connection.replay())
        #expect(replay == TerminalReplay(columns: 40, rows: 12, bytes: Data("hello\r\nworld".utf8)))
        let request = try #require(service.messages(ofType: "pane.terminal.replay").first)
        #expect(request["target"] as? String == "w1:p1")
        await connection.release()
    }

    @Test("主機沒有 terminal_replay 能力:不支援、不送請求")
    func replayNotAdvertised() async throws {
        let service = try await FakeHostService.start()
        defer { Task { await service.stop() } }
        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)

        #expect(!connection.supportsReplay)
        #expect(try await connection.replay() == nil)
        #expect(service.messages(ofType: "pane.terminal.replay").isEmpty)
        await connection.release()
    }

    @Test("主機沒有這個 Pane 的 model(invalid_message)或分塊數對不上:丟錯誤")
    func replayFailures() async throws {
        let missing = try await Self.replayService { $0.terminalReplayChunks = nil }
        defer { Task { await missing.stop() } }
        let first = try await Self.client(missing).control(target: "w1:p1", columns: 40, rows: 12)
        await #expect(throws: (any Error).self) { _ = try await first.replay() }
        await first.release()

        let short = try await Self.replayService {
            $0.terminalReplayChunks = [Data("a".utf8)]
            $0.terminalReplayDeclaredChunks = 2
        }
        defer { Task { await short.stop() } }
        let second = try await Self.client(short).control(target: "w1:p1", columns: 40, rows: 12)
        await #expect(throws: (any Error).self) { _ = try await second.replay() }
        await second.release()
    }

    @Test("分塊 index 缺號、重複、亂序:都視為不完整丟錯誤", arguments: [[0, 2], [0, 0], [1, 0]])
    func replayRejectsBrokenIndexes(indexes: [Int]) async throws {
        let service = try await Self.replayService {
            $0.terminalReplayChunks = [Data("a".utf8), Data("b".utf8)]
            $0.terminalReplayIndexes = indexes
        }
        defer { Task { await service.stop() } }
        let connection = try await Self.client(service).control(target: "w1:p1", columns: 40, rows: 12)
        await #expect(throws: (any Error).self) { _ = try await connection.replay() }
        await connection.release()
    }
}

@Suite("Pane 終端機 release 標記與 pollWhile 期限")
struct TerminalReleaseMarkTests {
    private struct PostFailed: Error {}

    @Test("release 送出成功:標記留著;送不出去:清掉,沒送出的 release 不算數")
    func markOnlyWhenPosted() async {
        let ok = TerminalReleaseMark()
        await ok.release { }
        #expect(ok.isRequested)

        let failed = TerminalReleaseMark()
        await failed.release { throw PostFailed() }
        #expect(!failed.isRequested)
    }

    @Test("先標記再送:送出途中(主機的關閉可能已到)標記已是真的")
    func markedBeforePostReturns() async {
        let mark = TerminalReleaseMark()
        await mark.release { #expect(mark.isRequested) }
    }

    private let start = ContinuousClock.now

    @Test("一般排程延遲不補期限;卡住的時間補回;補回總量有上限")
    func pollDeadlineCredit() {
        var deadline = PollDeadline(start: start, limit: .seconds(120))
        deadline.noteSleep(from: start, to: start + .milliseconds(300), expecting: .milliseconds(10))
        #expect(deadline.credited == .zero)

        deadline.noteSleep(from: start, to: start + .seconds(61), expecting: .milliseconds(10))
        #expect(deadline.credited > .seconds(60))
        #expect(!deadline.hasExpired(at: start + .seconds(150)))
        #expect(deadline.hasExpired(at: start + .seconds(190)))

        deadline.noteSleep(from: start, to: start + .seconds(500), expecting: .milliseconds(10))
        #expect(deadline.credited == PollDeadline.maximumCredit)
        #expect(!deadline.hasExpired(at: start + .seconds(209)))
        #expect(deadline.hasExpired(at: start + .seconds(210)))
    }
}
