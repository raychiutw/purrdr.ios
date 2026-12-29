import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 端到端(#777):app 的 HTTPS 連線程式碼對**真的主機服務執行檔**跑，背後是假 herdr(`scripts/e2e/fake-herdr.py`)。
/// 主機服務的來源與版本策略見 `docs/e2e-real-host-service.md`。沒有 `PURRDR_HOST_SERVICE_BINARY` 時略過。
@Suite("端到端:真主機服務加假 herdr", .serialized)
struct RealHostServiceEndToEndTests {
    private static let paneID = "w1:p6"

    /// 準備一台已配對的主機;`body` 結束後先斷線再收掉行程與暫存資料夾。
    /// 配對與 `body` 有 40 秒時限(短於 suite 的 1 分鐘):卡在不理會取消的 await 時以錯誤結束，不拖住整個 job。
    private static func withPairedHost(
        _ name: String = #function,
        _ body: @escaping @Sendable (RealHostService, HTTPSHostConnection) async throws -> Void
    ) async throws {
        RealHostService.trace("測試開始:\(name)")
        let host = try await RealHostService.start()
        let outcome: Result<Void, any Error>
        var connection: HTTPSHostConnection?
        do {
            let device = try await RealHostService.withDeadline("\(name) 配對", .seconds(20)) { try await host.pairDevice() }
            let paired = host.connection(token: device.deviceToken)
            connection = paired
            try await RealHostService.withDeadline("\(name) 本體", .seconds(40)) { try await body(host, paired) }
            outcome = .success(())
        } catch {
            outcome = .failure(error)
        }
        await Self.tearDown(name, host: host, connection: connection)
        try outcome.get()
    }

    /// 先斷線(有時限)再停服務；順序反過來會讓連線在服務消失後才收尾。
    private static func tearDown(_ name: String, host: RealHostService, connection: HTTPSHostConnection?) async {
        if let connection {
            do {
                try await RealHostService.withDeadline("\(name) 斷線", .seconds(10)) { await connection.disconnect() }
            } catch {
                RealHostService.trace("\(name) 斷線逾時，照樣收掉服務")
            }
        }
        await host.shutdown()
        RealHostService.trace("測試結束:\(name)")
    }

    /// 端到端的 workflow 設 `PURRDR_REQUIRE_HOST_SERVICE=1`:這時沒有真主機服務就紅，避免被安靜地略過。
    /// 一般的 `swift test`(沒設)照常略過端到端。
    @Test("端到端 workflow 上不能被略過")
    func isNotSkippedWhenRequired() {
        let isRequired = ProcessInfo.processInfo.environment["PURRDR_REQUIRE_HOST_SERVICE"] == "1"
        #expect(!isRequired || RealHostService.isAvailable, "workflow 要求端到端,但沒給 PURRDR_HOST_SERVICE_BINARY")
    }

    // MARK: - 列表

    @Test("列表:Agent 與狀態來自真主機服務轉送的 herdr snapshot", .enabled(if: RealHostService.isAvailable))
    func agentListShowsHerdrSnapshot() async throws {
        try await Self.withPairedHost { _, connection in
            let snapshot = try await connection.readSnapshot()

            #expect(snapshot.version == "0.9.5")
            let agent = try #require(snapshot.agents.first { $0.paneID == Self.paneID })
            #expect(agent.kind == "claude")
            #expect(agent.status == .idle)
            #expect(agent.session?.value == RealHostService.claudeSession)
        }
    }

    // MARK: - 協定

    @Test("協定:主機服務版本等於 vendor/purrdr-host/VERSION(沒同步或抓錯版本就紅)", .enabled(if: RealHostService.isAvailable))
    func hostServiceVersionMatchesSyncedVersion() async throws {
        try await Self.withPairedHost { _, connection in
            let reported = try await connection.hostServiceVersion()

            #expect(reported == (try RealHostService.expectedHostServiceVersion()))
        }
    }

    @Test("協定:沒配對的權杖被主機服務拒絕，要求重新配對", .enabled(if: RealHostService.isAvailable))
    func unknownTokenRequiresPairing() async throws {
        let name = "unknownTokenRequiresPairing"
        RealHostService.trace("測試開始:\(name)")
        let host = try await RealHostService.start()
        let connection = host.connection(token: "purrdr_dt_not-paired")

        let readError: (any Error)?
        do {
            try await RealHostService.withDeadline("\(name) 本體", .seconds(40)) { _ = try await connection.readSnapshot() }
            readError = nil
        } catch {
            readError = error
        }
        await Self.tearDown(name, host: host, connection: connection)

        guard let readError else {
            Issue.record("沒配對的權杖不該讀得到 snapshot")
            return
        }
        #expect((readError as? HostServiceError)?.requiresPairing == true, "\(readError)")
    }

    // MARK: - 聊天

    @Test("聊天:讀對話紀錄、送文字後 pane 畫面與狀態更新", .enabled(if: RealHostService.isAvailable))
    func chatReadsTranscriptAndSendsText() async throws {
        try await Self.withPairedHost { host, connection in
            let location = TranscriptLocation(locator: .claude, reference: .id(RealHostService.claudeSession), cwd: "/Users/demo/Projects/garden-journal")
            let file = try await connection.locateTranscript(location)
            let chunk = try await connection.readTranscriptWindow(path: file.path, end: file.size, lines: 10, maxBytes: 1 << 16)
            #expect(chunk.lines.count == 2)
            #expect(chunk.lines.first?.contains("整理植物照片") == true)

            try await connection.sendText(paneID: Self.paneID, text: "繼續 e2e", expecting: .none)

            let screen = try await connection.readPaneScreen(paneID: Self.paneID, lines: 20, format: .text)
            #expect(screen.contains("繼續 e2e"))
            let snapshot = try await connection.readSnapshot()
            #expect(snapshot.agents.first { $0.paneID == Self.paneID }?.status == .working)
            #expect(host.herdrRequests.contains { $0["method"] as? String == "pane.send_text" })
        }
    }

    // MARK: - 聊天通道(ADR-0024)

    private static func transcriptPath(_ connection: HTTPSHostConnection) async throws -> String {
        let location = TranscriptLocation(locator: .claude, reference: .id(RealHostService.claudeSession), cwd: "/Users/demo/Projects/garden-journal")
        return try await connection.locateTranscript(location).path
    }

    @Test("聊天通道:開啟給已解析的快照與游標,送字後 Agent 寫入的新訊息以增量推送", .enabled(if: RealHostService.isAvailable))
    func conversationSnapshotThenIncrement() async throws {
        try await Self.withPairedHost { host, connection in
            let path = try await Self.transcriptPath(connection)
            let stream = try await connection.openConversation(path: path, limit: 50, maxBytes: nil, cursor: nil)
            #expect(stream.page.reset)
            #expect(stream.page.messages.count == 2)
            #expect(stream.page.messages.first?.contains("整理植物照片") == true)
            #expect(stream.page.cursor != nil)
            #expect(stream.page.olderCursor == nil)

            try await connection.sendText(paneID: Self.paneID, text: "繼續 e2e", expecting: .none)
            try host.appendClaudeTranscript(lines: [
                #"{"type":"user","message":{"role":"user","content":"繼續 e2e"},"uuid":"u2","timestamp":"2026-12-02T01:00:05.000Z"}"#,
            ])

            var updates = stream.updates.makeAsyncIterator()
            let update = try #require(try await updates.next())
            #expect(!update.page.reset)
            #expect(update.page.messages.contains { $0.contains("繼續 e2e") })
            await connection.closeConversation(streamID: stream.streamID)
        }
    }

    @Test("聊天通道:往前翻頁拿到較早的訊息,到最前面時沒有 older_cursor", .enabled(if: RealHostService.isAvailable))
    func conversationPagesBackwards() async throws {
        try await Self.withPairedHost { _, connection in
            let path = try await Self.transcriptPath(connection)
            let stream = try await connection.openConversation(path: path, limit: 1, maxBytes: nil, cursor: nil)
            #expect(stream.page.messages.count == 1)
            let olderCursor = try #require(stream.page.olderCursor)

            let older = try await connection.readOlderConversation(path: path, cursor: olderCursor, limit: 1, maxBytes: nil)

            #expect(!older.reset)
            #expect(older.messages.first?.contains("整理植物照片") == true)
            #expect(older.olderCursor == nil)
            await connection.closeConversation(streamID: stream.streamID)
        }
    }

    // MARK: - 終端機

    @Test("終端機:第一個 frame 是整張畫面，輸入回聲，release 結束", .enabled(if: RealHostService.isAvailable))
    func paneTerminalEchoesInputAndReleases() async throws {
        try await Self.withPairedHost { _, connection in
            let terminal = try await connection.openPaneTerminal(target: Self.paneID, columns: 40, rows: 12, takeover: false, userOpened: false)
            var events = terminal.events.makeAsyncIterator()

            guard case .frame(let first)? = await events.next() else {
                Issue.record("第一個事件不是 frame")
                return
            }
            #expect(first.full)
            #expect(first.columns == 40 && first.rows == 12)

            try await terminal.send(bytes: Data("echo-e2e".utf8))
            guard case .frame(let echoed)? = await events.next() else {
                Issue.record("輸入後沒有 frame")
                return
            }
            #expect(String(decoding: echoed.bytes, as: UTF8.self).contains("echo-e2e"))

            await terminal.release()
            guard case .closed(let reason)? = await events.next() else {
                Issue.record("release 後沒有 closed")
                return
            }
            #expect(reason == .detached)
        }
    }

    // MARK: - 斷線續接

    @Test("斷線續接:主機服務重啟後事件串流結束，同一條連線重新讀列表並收到之後的事件", .enabled(if: RealHostService.isAvailable))
    func connectionRecoversAfterServiceRestart() async throws {
        try await Self.withPairedHost { host, connection in
            let before = try await connection.subscribeToEvents([.agentStatusChanged(paneID: Self.paneID)])
            var beforeEvents = before.makeAsyncIterator()
            #expect(try await beforeEvents.next() == .subscriptionStarted)

            try await host.restartService()

            // 舊的事件串流因斷線結束(以錯誤或正常結束都算)。
            let ended: Bool
            do { ended = try await beforeEvents.next() == nil } catch { ended = true }
            #expect(ended)

            let snapshot = try await Self.retrying { try await connection.readSnapshot() }
            #expect(snapshot.agents.contains { $0.paneID == Self.paneID })

            let after = try await Self.retrying { try await connection.subscribeToEvents([.agentStatusChanged(paneID: Self.paneID)]) }
            var afterEvents = after.makeAsyncIterator()
            #expect(try await afterEvents.next() == .subscriptionStarted)
            try await connection.sendText(paneID: Self.paneID, text: "斷線後", expecting: .none)
            let pushed = try await afterEvents.next()
            #expect(pushed == .event(name: "pane.agent_status_changed", paneID: Self.paneID))
        }
    }

    /// 重啟後第一次呼叫可能還在重連:重試到成功(上限 20 秒)。
    private static func retrying<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        var result: T?
        var lastError: any Error = CancellationError()
        _ = await pollUntil(limit: .seconds(20), interval: .milliseconds(200), isolation: nil) {
            do { result = try await operation(); return true } catch { lastError = error; return false }
        }
        if let result { return result }
        throw lastError
    }
}
