import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 端到端(#777):app 的 HTTPS 連線程式碼對**真的主機服務執行檔**跑，背後是假 herdr(`scripts/e2e/fake-herdr.py`)。
/// 主機服務的來源與版本策略見 `docs/e2e-real-host-service.md`。沒有 `PURRDR_HOST_SERVICE_BINARY` 時略過。
@Suite("端到端:真主機服務加假 herdr", .serialized, .timeLimit(.minutes(1)))
struct RealHostServiceEndToEndTests {
    private static let paneID = "w1:p6"

    /// 準備一台已配對的主機;`body` 結束後一律收掉行程與暫存資料夾。
    private static func withPairedHost(
        _ body: (RealHostService, HTTPSHostConnection) async throws -> Void
    ) async throws {
        let host = try RealHostService.start()
        defer { host.shutdown() }
        let device = try await host.pairDevice()
        let connection = host.connection(token: device.deviceToken)
        do { try await body(host, connection) } catch {
            await connection.disconnect()
            throw error
        }
        await connection.disconnect()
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
        let host = try RealHostService.start()
        defer { host.shutdown() }
        let connection = host.connection(token: "purrdr_dt_not-paired")
        defer { Task { await connection.disconnect() } }

        do {
            _ = try await connection.readSnapshot()
            Issue.record("沒配對的權杖不該讀得到 snapshot")
        } catch {
            #expect((error as? HostServiceError)?.requiresPairing == true, "\(error)")
        }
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

    // MARK: - 終端機

    @Test("終端機:第一個 frame 是整張畫面，輸入回聲，release 結束", .enabled(if: RealHostService.isAvailable))
    func paneTerminalEchoesInputAndReleases() async throws {
        try await Self.withPairedHost { _, connection in
            let terminal = try await connection.openPaneTerminal(target: Self.paneID, columns: 40, rows: 12, takeover: false)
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

            try host.restartService()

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
        let deadline = ContinuousClock.now + .seconds(20)
        var lastError: any Error = CancellationError()
        while ContinuousClock.now < deadline {
            do { return try await operation() } catch {
                lastError = error
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        throw lastError
    }
}
