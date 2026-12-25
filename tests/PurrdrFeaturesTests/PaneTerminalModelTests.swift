import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import SwiftTerm
import Synchronization
import Testing

/// Pane 終端機畫面的 model:經假主機回放 #4 spike 錄下的 `terminal session control` 串流。
@MainActor
@Suite("Pane 終端機")
struct PaneTerminalModelTests {
    static func control(columns: Int = 40, rows: Int = 12, takeover: Bool = false) -> String {
        HerdrCommand.terminalSessionControl(target: "w1:p1", columns: columns, rows: rows, takeover: takeover)
    }

    /// 去抖的等待注入假的(預設一直等到被取消)，測試不依賴真實時間。
    static func makeModel(
        _ host: FakeHost, debounce: Duration = .milliseconds(30),
        sleep: @escaping Sleep = RecordingSleeper().sleep,
        fontSizeStore: any TerminalFontSizeStore = InMemoryTerminalFontSizeStore(),
        systemFontSize: @escaping () -> Double = { 13 }
    ) -> PaneTerminalModel {
        PaneTerminalModel(client: PaneTerminalClient(channel: host), paneID: "w1:p1", title: "Tidy up the CSV export",
                          resizeDebounce: debounce, sleep: sleep, fontSizeStore: fontSizeStore,
                          systemFontSize: systemFontSize)
    }

    /// 同 `makeModel(_:)`,以假的主機連線(型別化的 Pane 終端機)接上,不經舊 SSH 假主機。
    static func makeModel(
        _ connection: FakeHostConnection, debounce: Duration = .milliseconds(30),
        sleep: @escaping Sleep = RecordingSleeper().sleep,
        fontSizeStore: any TerminalFontSizeStore = InMemoryTerminalFontSizeStore(),
        systemFontSize: @escaping () -> Double = { 13 }
    ) -> PaneTerminalModel {
        PaneTerminalModel(client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "Tidy up the CSV export",
                          resizeDebounce: debounce, sleep: sleep, fontSizeStore: fontSizeStore,
                          systemFontSize: systemFontSize)
    }

    /// 把錄製檔的 stdout 送進假主機。`finish: false` 時只送 frame(連線保持開著)。
    static func replay(_ fixture: String, on host: FakeHost, execution: Int = 0, finish: Bool = true) async {
        for line in Fixtures.sessionControlLines(fixture) {
            if !finish, String(decoding: line, as: UTF8.self).contains(#""type":"terminal.closed""#) { continue }
            await host.send(.stdout(line + [0x0A]), toExecution: execution)
        }
        if finish { await host.finish(execution: execution) }
    }

    /// 非同步對齊的等待上限(見 `asyncWaitLimit`)。
    static let timeout = asyncWaitLimit

    /// 以 SwiftTerm 的 headless 模擬器當畫面，驗證 frame 真的畫得出來。
    final class Screen: TerminalDelegate {
        lazy var terminal: Terminal = {
            var options = TerminalOptions.default
            options.cols = 40
            options.rows = 12
            return Terminal(delegate: self, options: options)
        }()

        func send(source: Terminal, data: ArraySlice<UInt8>) {}

        func feed(_ data: Data) { terminal.feed(byteArray: Array(data)) }

        var lines: [String] {
            (0..<terminal.rows).map {
                // herdr 會把整列補滿空白，所以去掉行尾空白再比。
                (terminal.getLine(row: $0)?.translateToString(
                    skipNullCellsFollowingWide: true, characterProvider: terminal.getCharacter(for:)
                ) ?? "").replacingOccurrences(of: " +$", with: "", options: .regularExpression)
            }
        }
    }

    static func sentLines(_ host: FakeHost, execution: Int = 0) async -> [NSDictionary] {
        guard await host.executions.count > execution else { return [] }
        return await host.executions[execution].stdinText.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? NSDictionary
        }
    }

    static func sentResizes(_ host: FakeHost) async -> [[Int?]] {
        await sentLines(host).filter { $0["type"] as? String == "terminal.resize" }.map { [$0["cols"] as? Int, $0["rows"] as? Int] }
    }

    static func sentInput(_ host: FakeHost, execution: Int = 0) async -> [UInt8] {
        await sentLines(host, execution: execution).compactMap { line -> [UInt8]? in
            guard line["type"] as? String == "terminal.input" else { return nil }
            return (line["bytes"] as? String).flatMap { Data(base64Encoded: $0) }.map(Array.init)
        }.flatMap { $0 }
    }

    /// 開好一條連線並收到第一個 frame。
    static func connected(
        _ host: FakeHost, debounce: Duration = .milliseconds(30),
        sleep: @escaping Sleep = RecordingSleeper().sleep
    ) async throws -> PaneTerminalModel {
        await host.expect(control(), reply: FakeReply(keepsOpen: true))
        let model = makeModel(host, debounce: debounce, sleep: sleep)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Self.timeout)
        try await host.send(.stdout(Fixtures.sessionControlLines("01-handshake-echo-release.stdout.ndjson").element(at: 0) + [0x0A]), toExecution: 0)
        try await waitUntil { model.status == .connected }
        return model
    }

    // MARK: - 連線與畫面

    @Test("畫面回報格數前不開連線;回報後以該格數開 control(不帶 --takeover),錄製的 frame 畫進模擬器")
    func connectsAfterSizeAndRendersFrames() async throws {
        let host = FakeHost()
        await host.expect(Self.control(), reply: FakeReply(keepsOpen: true))
        let model = Self.makeModel(host)
        let screen = Screen()
        model.attach { screen.feed($0) }
        #expect(model.status == .waitingForSize)
        #expect(await host.executions.isEmpty)

        model.viewDidResize(columns: 40, rows: 12)
        #expect(model.status == .connecting)
        #expect(model.statusText == "Connecting…")
        #expect(try await host.waitForExecutions(1, timeout: Self.timeout) == 1)
        await Self.replay("01-handshake-echo-release.stdout.ndjson", on: host, finish: false)
        try await waitUntil { screen.lines.contains("hello-world") }

        #expect(model.status == .connected)
        #expect(model.statusText == "Connected")
        #expect(try screen.lines.element(at: 0) == #"$ echo hello-""world"#)
        #expect(try screen.lines.element(at: 1) == "hello-world")
    }

    @Test("唯讀裝置(HTTPS 以 observe 接上):畫面照常更新，但按鍵、貼上、捲動、resize 都不送，並說明只能看")
    func readOnlyDeviceCanOnlyWatch() async throws {
        let connection = FakeHostConnection()
        await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson", readOnly: true)
        let model = PaneTerminalModel(client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "Tidy up the CSV export",
                                      resizeDebounce: .zero, sleep: { _ in })
        let screen = Screen()
        model.attach { screen.feed($0) }

        model.viewDidResize(columns: 40, rows: 12)
        try await waitUntil { screen.lines.contains("hello-world") }
        model.type(Data("x".utf8))
        model.press(.escape)
        model.paste("echo hi")
        model.scroll(.up, rows: 2, column: 0, row: 0)
        model.viewDidResize(columns: 60, rows: 15)

        #expect(model.status == .connected)
        #expect(!model.isInteractive)
        #expect(model.bannerText == "This device is paired read-only. You can watch this pane but not type.")
        // 哨兵:resize 去抖跑完後放開控制;release 排在所有輸入之後,送完代表沒有別的輸入在路上。
        await model.pendingResize?.wait()
        model.hangUp()
        await model.released()
        #expect(await connection.paneTerminalInputs.isEmpty)
        #expect(await connection.paneTerminalOpenings == [.init(target: "w1:p1", columns: 40, rows: 12, takeover: false)])
    }

    @Test("中文、emoji 寬字元與組合字元畫在正確的格子")
    func rendersWideCharacters() async throws {
        let host = FakeHost()
        await host.expect(Self.control(), reply: FakeReply(keepsOpen: true))
        let model = Self.makeModel(host)
        let screen = Screen()
        model.attach { screen.feed($0) }

        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Self.timeout)
        await Self.replay("07-unicode-colors.stdout.ndjson", on: host, finish: false)
        // 「中文輸入」在第 6 個 frame、`echo pasted` 在第 8 個:等到後者，否則高負載時會比 frame 早檢查。
        try await waitUntil { try screen.lines.element(at: 9) == "$ echo pasted" }

        // 寬字元各佔兩格、組合字元與基底同一格，後面的字沒有被擠歪。
        #expect(try screen.lines.element(at: 6) == "中文 🐱 é x")
        #expect(try screen.lines.element(at: 8) == "中文輸入")
        #expect(try screen.lines.element(at: 9) == "$ echo pasted")
    }

    @Test("模擬器還沒接上前到達的 frame 先暫存，接上時依序補畫")
    func buffersFramesUntilAttached() async throws {
        let host = FakeHost()
        await host.expect(Self.control(), reply: FakeReply(keepsOpen: true))
        let model = Self.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Self.timeout)
        // 整段回放(含結尾的 terminal.closed):事件依序處理，狀態變成中斷時，之前的 frame 一定都已暫存。
        await Self.replay("01-handshake-echo-release.stdout.ndjson", on: host)
        try await waitUntil { model.status == .disconnected }
        #expect(model.status == .disconnected)

        let screen = Screen()
        model.attach { screen.feed($0) }

        #expect(try screen.lines.element(at: 1) == "hello-world")
    }

    // MARK: - 結束、被拒、接管、重新連線

    @Test("已有別的 client 在操作 → 顯示被佔用並提供「接管」;接管以 --takeover 重開")
    func rejectedOffersTakeover() async throws {
        let host = FakeHost()
        await host.expect(Self.control(), reply: FakeReply(keepsOpen: true))
        await host.expect(Self.control(takeover: true), reply: FakeReply(keepsOpen: true))
        let model = Self.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Self.timeout)

        await Self.replay("06-takeover-B.stdout.ndjson", on: host)
        try await waitUntil { model.status == .inUse }

        #expect(model.status == .inUse)
        #expect(model.canTakeOver)
        #expect(!model.canReconnect)

        model.takeOver()
        #expect(try await host.waitForExecutions(2, timeout: Self.timeout) == 2)
        #expect(await host.executions.map(\.command) == [Self.control(), Self.control(takeover: true)])
        #expect(model.status == .connecting)
    }

    /// 主機以結構化結束原因收尾(不出現 herdr 原文),model 只依 code 對應。
    private static func modelEnding(with ending: PaneTerminalEvent, events: DiagnosticEvents? = nil) async -> PaneTerminalModel {
        let connection = FakeHostConnection()
        await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson", ending: ending)
        let model = PaneTerminalModel(client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "Tidy up the CSV export",
                                      resizeDebounce: .zero, sleep: { _ in }, diagnosticEvents: events)
        model.viewDidResize(columns: 40, rows: 12)
        return model
    }

    @Test("主機的結構化原因碼 → 狀態(不看原文)", arguments: [
        (TerminalCloseReason.alreadyAttached, TerminalStatus.inUse),
        (.takenOver, .takenOver),
        (.exited, .ended),
        (.detached, .disconnected),
        (.unknown, .disconnected),
    ])
    func closeCodeDrivesStatus(reason: TerminalCloseReason, status: TerminalStatus) async throws {
        let model = await Self.modelEnding(with: .closed(reason))
        try await waitUntil { model.status == status }
        #expect(model.status == status)
    }

    @Test("failed 的 code:herdr 沒裝 → 白話說明;主機沒宣告 → 請更新主機服務;其餘 → 一般說明,都不秀 stderr")
    func failedCodeDrivesMessage() async throws {
        let missing = await Self.modelEnding(with: .failed(.herdrNotInstalled, exitCode: 127, message: "raw stderr"))
        try await waitUntil { if case .unavailable = missing.status { true } else { false } }
        #expect(missing.status == .unavailable(String(localized: "herdr isn’t installed on this host.")))

        let old = await Self.modelEnding(with: .failed(.hostUpdateRequired, exitCode: 127, message: "raw stderr"))
        try await waitUntil { if case .unavailable = old.status { true } else { false } }
        #expect(old.status == .unavailable(String(localized: "Update the host service to see why this pane couldn’t open.")))

        let other = await Self.modelEnding(with: .failed(.unknown, exitCode: 3, message: "raw stderr"))
        try await waitUntil { if case .unavailable = other.status { true } else { false } }
        #expect(other.status == .unavailable(String(localized: "Couldn’t open this Pane.")))
    }

    @Test("failed 的 stderr 不當主句,放進預設收起的詳細資訊;重新連線後清掉")
    func failedKeepsHostMessageAsDetails() async throws {
        let model = await Self.modelEnding(with: .failed(.unknown, exitCode: 3, message: "  herdr: cannot connect\n"))
        try await waitUntil { if case .unavailable = model.status { true } else { false } }
        #expect(model.bannerText == String(localized: "Couldn’t open this Pane."))
        #expect(model.bannerDetails == "herdr: cannot connect")

        let empty = await Self.modelEnding(with: .failed(.unknown, exitCode: 3, message: " "))
        try await waitUntil { if case .unavailable = empty.status { true } else { false } }
        #expect(empty.bannerDetails == nil)
    }

    @Test("原因不明的結束:仍可重新連線,但文字與一般斷線不同")
    func unknownCloseHasDistinctText() async throws {
        let unknown = await Self.modelEnding(with: .closed(.unknown))
        try await waitUntil { unknown.status == .disconnected }
        let detached = await Self.modelEnding(with: .closed(.detached))
        try await waitUntil { detached.status == .disconnected }

        #expect(unknown.canReconnect)
        #expect(unknown.statusText == String(localized: "Connection Ended"))
        #expect(unknown.bannerText == String(localized: "The connection ended and the reason isn’t known. Reconnect to pick up where this pane is now."))
        #expect(detached.statusText == String(localized: "Connection Lost"))
        #expect(detached.bannerText != unknown.bannerText)
    }

    @Test("程式結束(exited):狀態是已結束,並放開控制(送出 release)")
    func exitedReleasesControl() async throws {
        let connection = FakeHostConnection()
        await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson", ending: .closed(.exited))
        let model = PaneTerminalModel(client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "Tidy up the CSV export",
                                      resizeDebounce: .zero, sleep: { _ in })
        model.viewDidResize(columns: 40, rows: 12)
        try await waitUntil { model.status == .ended }
        try await waitUntil { await connection.paneTerminalReleaseCount >= 1 }

        #expect(model.status == .ended)
        #expect(await connection.paneTerminalReleaseCount >= 1)
    }

    @Test("unknown 記一筆診斷類別(只有類別)")
    func unknownReasonIsRecorded() async throws {
        let recorded = Mutex<[DiagnosticEvent]>([])
        let events = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { event in recorded.withLock { $0.append(event) } })
        let model = await Self.modelEnding(with: .closed(.unknown), events: events)
        try await waitUntil { model.status == .disconnected }
        await events.flush()
        let kinds = recorded.withLock { $0 }.compactMap { event -> String? in
            if case .interpretationUnknown(let kind, _) = event { kind } else { nil }
        }
        #expect(kinds == ["pane_terminal_close"])
    }

    @Test("被別人接管 → 可以再接管回來")
    func takenOverOffersTakeover() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host)

        await host.send(.stdout(Data(#"{"reason":"terminal attach taken over","type":"terminal.closed"}"#.utf8) + [0x0A]), toExecution: 0)
        try await waitUntil { model.status == .takenOver }

        #expect(model.status == .takenOver)
        #expect(model.canTakeOver)
    }

    @Test("沒有 terminal.closed 就 EOF → 連線中斷，可重新連線;重新連線不帶 --takeover、沿用目前格數")
    func disconnectOffersReconnect() async throws {
        let host = FakeHost()
        await host.expect(Self.control(), reply: FakeReply(keepsOpen: true))
        await host.expect(Self.control(), reply: FakeReply(keepsOpen: true))
        let model = Self.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Self.timeout)

        await Self.replay("12-sigkill-then-reattach.stdout.ndjson", on: host)
        try await waitUntil { model.status == .disconnected }

        #expect(model.status == .disconnected)
        #expect(model.statusText == "Connection Lost")
        #expect(model.canReconnect)
        #expect(!model.canTakeOver)

        model.reconnect()
        #expect(try await host.waitForExecutions(2, timeout: Self.timeout) == 2)
        #expect(await host.executions.last?.command == Self.control())
    }

    @Test("Pane 裡的程式結束 → 已結束，不提供重新連線")
    func exitedEnds() async throws {
        let host = FakeHost()
        await host.expect(Self.control(), reply: FakeReply(keepsOpen: true))
        let model = Self.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Self.timeout)

        await Self.replay("14-exited-control.stdout.ndjson", on: host)
        try await waitUntil { model.status == .ended }

        #expect(model.statusText == "Ended")
        #expect(!model.canReconnect)
        #expect(!model.canTakeOver)
    }

    @Test("找不到 Pane 或 herdr 沒跑起來 → 說明原因，不提供重新連線(永遠不會成功)")
    func notFoundIsUnavailable() async throws {
        let host = FakeHost()
        await host.expect(Self.control(), reply: FakeReply(keepsOpen: true))
        let model = Self.makeModel(host)
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Self.timeout)

        await Self.replay("13-not-found-control.stdout.ndjson", on: host)
        try await waitUntil { if case .unavailable = model.status { true } else { false } }

        #expect(model.status == .unavailable("This pane no longer exists on the host."))
        #expect(!model.canReconnect)
    }

    @Test("掛斷(離開畫面、進背景)送 release 並關閉 stdin;之後可重新連線，不自動重連")
    func hangUpReleases() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host)

        model.hangUp()
        #expect(try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { $0.closedStdin })

        #expect(await Self.sentLines(host).last == ["type": "terminal.release"])
        #expect(model.status == .disconnected)
        // 連線整個收掉後(通道關閉)仍然只有一次執行。
        #expect(try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { $0.closed })
        #expect(await host.executions.count == 1)
    }

    // MARK: - 尺寸

    @Test("尺寸改變去抖後只送最後一次;0 格不送")
    func resizeIsDebounced() async throws {
        let host = FakeHost()
        let gate = DebounceGate()
        let model = try await Self.connected(host, debounce: .milliseconds(120), sleep: gate.sleep)

        // 像鍵盤滑出的動畫：去抖時間到之前就來了新尺寸。
        model.viewDidResize(columns: 50, rows: 14)
        model.viewDidResize(columns: 0, rows: 14)
        model.viewDidResize(columns: 60, rows: 15)
        model.viewDidResize(columns: 70, rows: 16)
        try await waitUntil { await gate.requested.count == 3 }
        // 去抖時間到：還在等的(沒被取消的)全部醒來。
        await gate.open()
        #expect(try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { $0.stdinText.contains("terminal.resize") })

        #expect(await Self.sentResizes(host) == [[70, 16]])
        #expect(await gate.requested == [.milliseconds(120), .milliseconds(120), .milliseconds(120)])
        // 前兩次的去抖被新尺寸取消，只有最後一次等滿。
        #expect(await gate.completed == 1)
    }

    @Test("格數限制在合理範圍(herdr 會接受 5000 欄並回很大的 frame)")
    func resizeIsClamped() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host, sleep: RecordingSleeper { _ in true }.sleep)

        model.viewDidResize(columns: 5000, rows: 900)
        #expect(try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { $0.stdinText.contains("terminal.resize") })

        #expect(await Self.sentResizes(host) == [[500, 200]])
    }

    // MARK: - 按鍵列與輸入

    @Test("鍵盤輸入照原樣送往遠端(含 Ctrl 組合鍵與 Esc)")
    func typedInputGoesToHost() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host)

        model.type(Data("ls\r".utf8))
        model.type(Data([0x03]))
        model.press(.escape)
        _ = try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { $0.stdinText.split(separator: "\n").count >= 3 }

        #expect(await Self.sentInput(host) == Array("ls\r".utf8) + [0x03, 0x1B])
    }

    @Test("Ctrl 黏著：鎖定後下一顆鍵(按鍵列或軟體鍵盤)帶 Ctrl,送出後放開")
    func stickyControl() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host)

        model.toggle(.control)
        #expect(model.modifiers == .control)
        model.type(Data("c".utf8))
        #expect(model.modifiers.isEmpty)
        model.toggle(.control)
        model.press(.up)
        #expect(model.modifiers.isEmpty)
        model.press(.character("/"))
        _ = try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { $0.stdinText.split(separator: "\n").count >= 3 }

        #expect(await Self.sentInput(host) == [0x03] + Array("\u{1B}[1;5A".utf8) + [0x2F])
    }

    @Test("實體鍵盤的修飾鍵與黏著修飾鍵合併送出，送出後放開黏著鍵")
    func hardwareModifiersMergeWithSticky() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host)

        model.press(.up, adding: .shift)
        model.toggle(.control)
        model.press(.left, adding: .alt)
        #expect(model.modifiers.isEmpty)
        _ = try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { $0.stdinText.split(separator: "\n").count >= 2 }

        #expect(await Self.sentInput(host) == Array("\u{1B}[1;2A\u{1B}[1;7D".utf8))
    }

    @Test("貼上一律包 bracketed paste 標記，一則送出")
    func pasteIsBracketed() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host)

        model.paste("echo pasted")
        _ = try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { !$0.stdin.isEmpty }

        #expect(await Self.sentInput(host) == Array("\u{1B}[200~echo pasted\u{1B}[201~".utf8))
        #expect(await Self.sentLines(host).count == 1)
    }

    @Test("太大的貼上不送(切塊會破壞 bracketed paste),並提示")
    func oversizedPasteIsRejected() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host)

        model.paste(String(repeating: "x", count: 300 * 1024))
        // 輸入依序送出：之後的一顆鍵送到了，前面的貼上若有送一定排在它前面。
        model.press(.escape)
        _ = try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { !$0.stdin.isEmpty }

        #expect(await Self.sentLines(host).count == 1)
        #expect(await Self.sentInput(host) == [0x1B])
        #expect(model.notice?.text == "This paste is too large to send to the terminal.")
    }

    @Test("單指滑動每滑過一列送一則 lines:1 的 terminal.scroll(由 herdr 決定捲動方式)")
    func scrollSendsOneMessagePerRow() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host)

        model.scroll(.up, rows: 3, column: 5, row: 4)
        _ = try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { $0.stdinText.split(separator: "\n").count >= 3 }

        let scrolls = await Self.sentLines(host)
        #expect(scrolls.count == 3)
        #expect(scrolls.allSatisfy {
            $0 == ["type": "terminal.scroll", "direction": "up", "lines": 1, "source": "wheel", "column": 5, "row": 4, "modifiers": 0]
        })
    }

    // MARK: - 捲動送出佇列

    /// 可手動推進的時鐘。
    final class ScrollClock {
        var now = ContinuousClock.now
        func advance(_ duration: Duration) { now = now.advanced(by: duration) }
    }

    /// 捲動佇列用的 model:時鐘手動推進，每 33ms 的送出由 `flushScroll()` 手動觸發。
    static func connectedForScroll(_ host: FakeHost, clock: ScrollClock) async throws -> PaneTerminalModel {
        await host.expect(control(), reply: FakeReply(keepsOpen: true))
        let model = PaneTerminalModel(client: PaneTerminalClient(channel: host), paneID: "w1:p1", title: "Tidy up the CSV export",
                                      resizeDebounce: .milliseconds(30), sleep: RecordingSleeper().sleep, now: { clock.now })
        model.viewDidResize(columns: 40, rows: 12)
        _ = try await host.waitForExecutions(1, timeout: Self.timeout)
        try await host.send(.stdout(Fixtures.sessionControlLines("01-handshake-echo-release.stdout.ndjson").element(at: 0) + [0x0A]), toExecution: 0)
        try await waitUntil { model.status == .connected }
        return model
    }

    /// 同 `connectedForScroll(_:clock:)`,以 `FakeHostConnection` 回放握手與第一個 frame。
    static func connectedForScroll(_ connection: FakeHostConnection, clock: ScrollClock) async throws -> PaneTerminalModel {
        await connection.expectPaneTerminal(replaying: "01-handshake-echo-release.stdout.ndjson")
        let model = PaneTerminalModel(client: PaneTerminalClient(connection: connection), paneID: "w1:p1", title: "Tidy up the CSV export",
                                      resizeDebounce: .milliseconds(30), sleep: RecordingSleeper().sleep, now: { clock.now })
        model.viewDidResize(columns: 40, rows: 12)
        try await waitUntil { model.status == .connected }
        return model
    }

    /// app 實際送出的一則捲動(型別化輸入)。
    struct SentScroll: Equatable {
        let direction: TerminalInput.ScrollDirection
        let lines: Int
        let source: TerminalInput.ScrollSource
    }

    static func sentScrollInputs(_ connection: FakeHostConnection) async -> [SentScroll] {
        var result: [SentScroll] = []
        for input in await connection.paneTerminalInputs {
            if case .scroll(let direction, let lines, _, _, let source) = input {
                result.append(SentScroll(direction: direction, lines: lines, source: source))
            }
        }
        return result
    }

    /// 送一個 `~` 當終點,等它出現:之前排隊要送的捲動都已經送出(`FakeHostConnection` 版)。
    static func waitForSentinel(_ connection: FakeHostConnection, _ model: PaneTerminalModel) async throws {
        model.type(Data("~".utf8))
        try await waitUntil {
            await connection.paneTerminalInputs.contains { input in
                if case .bytes(let data) = input { return data.contains(0x7E) }
                return false
            }
        }
    }

    /// 送一個 `~` 當終點，等它出現:之前排隊要送的捲動都已經送出。
    static func waitForSentinel(_ host: FakeHost, _ model: PaneTerminalModel) async throws {
        model.type(Data("~".utf8))
        try await waitUntil { await sentInput(host).contains(0x7E) }
    }

    static func sentScrolls(_ host: FakeHost, direction: String) async -> [NSDictionary] {
        await sentLines(host).filter { $0["type"] as? String == "terminal.scroll" && $0["direction"] as? String == direction }
    }

    @Test("連續捲動合併，待送量不超過 12 列")
    func scrollQueueCapsPendingAtTwelveRows() async throws {
        let host = FakeHost()
        let clock = ScrollClock()
        let model = try await Self.connectedForScroll(host, clock: clock)

        model.scroll(.up, rows: 30, column: 0, row: 0)
        for _ in 0..<6 { model.flushScroll() }
        try await Self.waitForSentinel(host, model)

        #expect(await Self.sentScrolls(host, direction: "up").count == 12)
    }

    @Test("每 33ms 最多送出 3 則捲動訊息")
    func scrollQueueSendsAtMostThreePerTick() async throws {
        let host = FakeHost()
        let clock = ScrollClock()
        let model = try await Self.connectedForScroll(host, clock: clock)

        model.scroll(.up, rows: 12, column: 0, row: 0)
        try await waitUntil { await Self.sentScrolls(host, direction: "up").count >= 3 }
        #expect(await Self.sentScrolls(host, direction: "up").count == 3)

        model.flushScroll()
        try await waitUntil { await Self.sentScrolls(host, direction: "up").count >= 6 }
        #expect(await Self.sentScrolls(host, direction: "up").count == 6)
    }

    @Test("佇列送空後 33ms 內再捲動也不立即送出:連續呼叫每拍最多送 3 列")
    func scrollCooldownHoldsAfterQueueDrains() async throws {
        let host = FakeHost()
        let clock = ScrollClock()
        let model = try await Self.connectedForScroll(host, clock: clock)

        model.scroll(.up, rows: 1, column: 0, row: 0)
        model.scroll(.up, rows: 2, column: 0, row: 0)
        model.scroll(.up, rows: 3, column: 0, row: 0)
        try await waitUntil { await Self.sentScrolls(host, direction: "up").count >= 1 }
        #expect(await Self.sentScrolls(host, direction: "up").count == 1, "冷卻期內只有第一列送出")

        model.flushScroll()
        try await waitUntil { await Self.sentScrolls(host, direction: "up").count >= 4 }
        // 哨兵:排在捲動之後的輸入送到主機時,之前送出的捲動都到了(沒有冷卻期的話是 6 列)。
        model.type(Data("z".utf8))
        try await waitUntil { await Self.sentLines(host).contains { $0["type"] as? String == "terminal.input" } }
        #expect(await Self.sentScrolls(host, direction: "up").count == 4, "下一拍再送 3 列")
    }

    @Test("排隊超過 200ms 的捲動不再送出")
    func scrollQueueDropsExpiredScrolls() async throws {
        let host = FakeHost()
        let clock = ScrollClock()
        let model = try await Self.connectedForScroll(host, clock: clock)

        model.scroll(.up, rows: 9, column: 0, row: 0)
        clock.advance(.milliseconds(201))
        model.flushScroll()
        try await Self.waitForSentinel(host, model)

        #expect(await Self.sentScrolls(host, direction: "up").count == 3)
    }

    @Test("按鍵、貼上進來時，待送捲動被清空，按鍵立即送出", arguments: ["type", "press", "paste"])
    func keyInputClearsPendingScrolls(input: String) async throws {
        let host = FakeHost()
        let clock = ScrollClock()
        let model = try await Self.connectedForScroll(host, clock: clock)

        model.scroll(.up, rows: 9, column: 0, row: 0)
        switch input {
        case "type": model.type(Data("x".utf8))
        case "press": model.press(.escape)
        default: model.paste("echo hi")
        }
        model.flushScroll()
        model.flushScroll()
        try await Self.waitForSentinel(host, model)

        #expect(await Self.sentScrolls(host, direction: "up").count == 3)
        #expect(!(await Self.sentInput(host)).isEmpty)
    }

    @Test("按鍵、貼上進來時輸入序號遞增(畫面據此停掉放手後的慣性,打字後不再被捲回去);捲動不算", arguments: ["type", "press", "paste"])
    func keyInputAdvancesInputSerial(input: String) async throws {
        let host = FakeHost()
        let clock = ScrollClock()
        let model = try await Self.connectedForScroll(host, clock: clock)

        let before = model.inputSerial
        model.scroll(.up, rows: 2, column: 0, row: 0)
        #expect(model.inputSerial == before, "捲動不是輸入,不該停掉慣性")
        switch input {
        case "type": model.type(Data("x".utf8))
        case "press": model.press(.escape)
        default: model.paste("echo hi")
        }
        #expect(model.inputSerial == before + 1)
        try await Self.waitForSentinel(host, model)
    }

    @Test("換方向時，反方向的待送量被清掉")
    func scrollQueueDropsOppositeDirectionOnReversal() async throws {
        let host = FakeHost()
        let clock = ScrollClock()
        let model = try await Self.connectedForScroll(host, clock: clock)

        model.scroll(.up, rows: 9, column: 0, row: 0)
        model.scroll(.down, rows: 2, column: 0, row: 0)
        model.flushScroll()
        try await Self.waitForSentinel(host, model)

        #expect(await Self.sentScrolls(host, direction: "up").count == 3)
        #expect(await Self.sentScrolls(host, direction: "down").count == 2)
    }

    @Test("實體鍵盤 Page Up／Down 送一則 source:page_key 的 terminal.scroll(herdr 依 Pane 狀態捲主機 scrollback 或送 Page 鍵)")
    func pageKeySendsPageKeyScroll() async throws {
        let host = FakeHost()
        let model = try await Self.connected(host)

        model.scrollPage(.up, rows: 12)
        model.scrollPage(.down, rows: 12)
        _ = try await host.waitForStdin(ofExecution: 0, timeout: Self.timeout) { $0.stdinText.components(separatedBy: "page_key").count > 2 }

        let scrolls = await Self.sentLines(host).filter { $0["type"] as? String == "terminal.scroll" }
        #expect(scrolls == [
            ["type": "terminal.scroll", "direction": "up", "lines": 12, "source": "page_key", "column": 0, "row": 0, "modifiers": 0],
            ["type": "terminal.scroll", "direction": "down", "lines": 12, "source": "page_key", "column": 0, "row": 0, "modifiers": 0],
        ])
    }

    @Test("沒有開著的連線時，按鍵與貼上不送(也不會丟錯)")
    func inputWithoutConnectionIsDropped() async {
        let host = FakeHost()
        let model = Self.makeModel(host)

        model.press(.escape)
        model.paste("x")

        #expect(!model.isInteractive)
        #expect(await host.executions.isEmpty)
    }

    // MARK: - 字級

    @Test("沒有偏好時字級取 footnote 點數，以系統預設字級下的 13pt 為上限，夾在 8–28pt(#998)")
    func fontSizeFollowsFootnoteWithoutPreference() {
        // 較小的系統文字大小照跟;XXXL(footnote 19pt)以上也只到 13pt,一屏看得到更多行、中文不鬆。
        #expect(Self.makeModel(FakeHost(), systemFontSize: { 12 }).fontSize == 12)
        #expect(Self.makeModel(FakeHost(), systemFontSize: { 19 }).fontSize == 13)
        #expect(Self.makeModel(FakeHost(), systemFontSize: { 40 }).fontSize == 13)
        #expect(Self.makeModel(FakeHost(), systemFontSize: { 4 }).fontSize == 8)
        // 沒有 UIKit 時的備援是系統預設字級下的 footnote(13pt)。
        #expect(TerminalFontSize.default == 13)
        let fallback = PaneTerminalModel(
            client: PaneTerminalClient(channel: FakeHost()), paneID: "w1:p1", title: "Tidy up the CSV export")
        #expect(fallback.fontSize == 13)
    }

    @Test("已存的舊預設 15pt 偏好照舊不變小；沒存偏好的才吃新預設(#998)")
    func savedFifteenPreferenceKept() {
        let kept = Self.makeModel(FakeHost(), fontSizeStore: InMemoryTerminalFontSizeStore(15), systemFontSize: { 13 })
        #expect(kept.fontSize == 15)
        #expect(kept.isDefaultFontSize == false)
        let fresh = Self.makeModel(FakeHost(), systemFontSize: { 13 })
        #expect(fresh.fontSize == 13)
        #expect(fresh.isDefaultFontSize)
    }

    @Test("選單的目前級:isDefaultFontSize 隨調整與預設大小切換(#998)")
    func menuKnowsWhetherAtDefault() {
        let model = Self.makeModel(FakeHost(), systemFontSize: { 13 })
        #expect(model.defaultFontSize == 13)
        #expect(model.isDefaultFontSize)
        model.adjustFontSize(by: 1)
        #expect(model.fontSize == 14)
        #expect(model.isDefaultFontSize == false)
        model.resetFontSize()
        #expect(model.fontSize == 13)
        #expect(model.isDefaultFontSize)
    }

    @Test("有偏好時大於預設上限也照偏好(#918)")
    func preferenceAboveDefaultCapWins() {
        let model = Self.makeModel(FakeHost(), fontSizeStore: InMemoryTerminalFontSizeStore(24), systemFontSize: { 21 })
        #expect(model.fontSize == 24)
    }

    @Test("有偏好時字級等於偏好值，不受系統文字大小變動影響；超出範圍的偏好夾回")
    func storedPreferenceWinsOverCallout() {
        let store = InMemoryTerminalFontSizeStore(20)
        var system = 15.0
        let model = Self.makeModel(FakeHost(), fontSizeStore: store, systemFontSize: { system })
        system = 12
        #expect(model.fontSize == 20)

        let outOfRange = Self.makeModel(FakeHost(), fontSizeStore: InMemoryTerminalFontSizeStore(99))
        #expect(outOfRange.fontSize == 28)
    }

    @Test("放大縮小寫入偏好並夾在 8–28pt")
    func adjustingWritesPreference() {
        let store = InMemoryTerminalFontSizeStore()
        let model = Self.makeModel(FakeHost(), fontSizeStore: store, systemFontSize: { 12 })

        model.adjustFontSize(by: 1)
        #expect(model.fontSize == 13)
        #expect(store.load() == 13)
        model.setFontSize(40)
        #expect(model.fontSize == 28)
        #expect(store.load() == 28)
        model.setFontSize(2)
        #expect(model.fontSize == 8)
    }

    @Test("預設大小清除偏好並回到 footnote 點數")
    func resetClearsPreference() {
        let store = InMemoryTerminalFontSizeStore(20)
        let model = Self.makeModel(FakeHost(), fontSizeStore: store, systemFontSize: { 12 })

        model.resetFontSize()
        #expect(model.fontSize == 12)
        #expect(store.load() == nil)
    }

    @Test("Pane 終端機調整的字級，登入 Shell 讀得到")
    func preferenceIsSharedWithLoginShell() {
        let store = InMemoryTerminalFontSizeStore()
        let paneModel = Self.makeModel(FakeHost(), fontSizeStore: store)
        let shellModel = LoginShellModel(channel: FakeHost(), title: "Studio Mac", fontSizeStore: store)

        paneModel.setFontSize(21)
        let reopened = LoginShellModel(channel: FakeHost(), title: "Studio Mac", fontSizeStore: store)
        #expect(shellModel.fontSize == 21, "字級每次從 store 讀,已開著的登入 Shell 也跟上")
        #expect(reopened.fontSize == 21)
    }

    // MARK: - 連結

    @Test("只開 http(s) 連結")
    func onlyWebLinksOpen() {
        #expect(PaneTerminalModel.openableURL("https://example.com/a")?.absoluteString == "https://example.com/a")
        #expect(PaneTerminalModel.openableURL("http://example.com") != nil)
        #expect(PaneTerminalModel.openableURL("file:///etc/passwd") == nil)
        #expect(PaneTerminalModel.openableURL("tel:123") == nil)
        #expect(PaneTerminalModel.openableURL("javascript:alert(1)") == nil)
    }
}
