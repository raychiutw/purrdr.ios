import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 其他來源的終端機(#1607):畫面照來源的欄列數,手機不持有、不要求改尺寸。
@MainActor
@Suite("來源持有尺寸的終端機")
struct SourceTerminalTests {
    static let fixture = "01-handshake-echo-release.stdout.ndjson"

    nonisolated static func agent(
        session: String? = "s1", kind: String = "codex", capabilities: Set<ConversationCapability> = [.terminal],
        cwd: String? = "/seeds"
    ) -> Agent {
        Agent(
            paneID: "nimbus:1", workspaceID: nil, kind: kind, status: .idle, cwd: cwd,
            session: session.map { AgentSessionReference(kind: "id", value: $0) },
            source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: capabilities))
    }

    static func stubAgent(_ agent: Agent?, on connection: FakeHostConnection) async {
        await connection.stub(snapshot: HostSnapshot(version: "0.9.5", agents: agent.map { [$0] } ?? []))
    }

    /// 畫面收到的東西,依送達順序:格數一定要在那批 bytes 之前。
    final class Recorder {
        enum Item: Equatable { case grid(TerminalGrid), output }
        var items: [Item] = []
    }

    static func model(
        _ connection: FakeHostConnection, sizing: TerminalSizing = .sourceOwned, sleeper: RecordingSleeper = RecordingSleeper()
    ) -> (PaneTerminalModel, Recorder) {
        let model = PaneTerminalModel(
            client: PaneTerminalClient(connection: connection), paneID: "nimbus:1", title: "Seed list", sizing: sizing,
            resizeDebounce: .zero, sleep: sleeper.sleep)
        let recorder = Recorder()
        model.attachSourceGrid { recorder.items.append(.grid($0)) }
        model.attach { _ in recorder.items.append(.output) }
        model.attachReplayRenderer { _ in recorder.items.append(.output) }
        return (model, recorder)
    }

    static func connected(
        _ sizing: TerminalSizing = .sourceOwned, readOnly: Bool = false, replay: FakeHostConnection.PaneTerminalReplayStub? = nil,
        ending: PaneTerminalEvent? = nil, agent: Agent = agent(), later: [Agent?] = []
    ) async throws -> (FakeHostConnection, PaneTerminalModel, Recorder) {
        let connection = FakeHostConnection()
        for next in [agent] + later { await stubAgent(next, on: connection) }
        await connection.expectPaneTerminal(replaying: fixture, readOnly: readOnly, replay: replay, ending: ending)
        let (model, recorder) = model(connection, sizing: sizing)
        model.viewDidResize(columns: 30, rows: 50)
        try await waitUntil { recorder.items.contains(.output) && (ending == nil || model.status != .connected) }
        return (connection, model, recorder)
    }

    /// 錄製檔的格數。
    static var sourceGrid: TerminalGrid {
        get throws {
            let line = try #require(Fixtures.sessionControlLines(fixture).first)
            let object = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
            return TerminalGrid(columns: try #require(object["width"] as? Int), rows: try #require(object["height"] as? Int))
        }
    }

    @Test("格數以主機的畫面為準,且在那批輸出之前交給畫面")
    func gridComesFirst() async throws {
        let (_, _, recorder) = try await Self.connected()

        #expect(recorder.items.first == .grid(try Self.sourceGrid))
        #expect(recorder.items.filter { $0 != .output }.count == 1)
    }

    @Test("手機持有尺寸(herdr)不回報主機的格數")
    func deviceOwnedHasNoSourceGrid() async throws {
        let (_, _, recorder) = try await Self.connected(.deviceOwned)

        #expect(!recorder.items.contains { $0 != .output })
    }

    @Test("看與輸入都不要求改尺寸、不送捲動;按鍵照送")
    func neverResizesOrScrolls() async throws {
        let (connection, model, _) = try await Self.connected()

        model.viewDidResize(columns: 60, rows: 20)
        #expect(!model.hasScheduledResize)
        model.scroll(.up, rows: 3, column: 0, row: 0)
        model.jumpToLatest()
        model.press(.escape)
        try await waitUntil { await !connection.paneTerminalInputs.isEmpty }

        #expect(await connection.paneTerminalInputs == [.bytes(Data([0x1B]))])
        #expect(!model.usesRemoteScroll)
    }

    @Test("alternate screen 的實體 Page 鍵:送按鍵,不送捲動訊息")
    func pageKeyOnAlternateScreen() async throws {
        let (connection, model, _) = try await Self.connected()
        #expect(model.scrollsPagesLocally)
        model.setProgramHandlesScroll(true)

        #expect(!model.scrollsPagesLocally)
        model.scrollPage(.up, rows: 20)
        model.scrollPage(.down, rows: 20)
        try await waitUntil { await connection.paneTerminalInputs.count == 2 }

        #expect(await connection.paneTerminalInputs == [.bytes(Data("\u{1B}[5~".utf8)), .bytes(Data("\u{1B}[6~".utf8))])
    }

    @Test("唯讀裝置只能看")
    func readOnly() async throws {
        let (connection, model, _) = try await Self.connected(readOnly: true)

        model.press(.enter)
        model.type(Data("x".utf8))
        model.setProgramHandlesScroll(true)
        model.scrollPage(.up, rows: 5)
        model.hangUp()
        await model.released()

        #expect(!model.isInteractive)
        #expect(await connection.paneTerminalInputs.isEmpty)
    }

    @Test("重播以它自己的格數排版:先交格數,再交內容")
    func replayKeepsSourceGrid() async throws {
        let replay = TerminalReplay(columns: 160, rows: 45, bytes: Data("history".utf8))
        let (_, _, recorder) = try await Self.connected(replay: .content(replay))

        try await waitUntil { recorder.items.filter { $0 == .output }.count >= 2 }
        #expect(recorder.items.first == .grid(TerminalGrid(columns: 160, rows: 45)))
        #expect(recorder.items.contains(.grid(try Self.sourceGrid)))
    }

    @Test("沒有主機的 pane.read 可問:選取文字用本機緩衝")
    func selectTextUsesLocalBuffer() async throws {
        let (_, model, _) = try await Self.connected()

        #expect(model.textSource == .localBuffer)
    }

    @Test("沒有重播時不宣稱「已到最早的記錄」")
    func noEarliestClaimWithoutReplay() async throws {
        let (_, model, _) = try await Self.connected()

        model.setReachedEarliestHistory(true)

        #expect(!model.reachedEarliestHistory)
    }

    @Test("結束時用白話說明,不提 Pane,也不自動重送", arguments: [
        (TerminalCloseReason.notFound, "This agent is no longer there. Go back to the chat list and open it again."),
        (.exited, "This agent’s terminal has closed."),
        (.unknown, "The connection ended and the reason isn’t known. What you typed last may not have arrived, so check the screen after reconnecting."),
    ])
    func plainBanners(reason: TerminalCloseReason, banner: String) async throws {
        let (connection, model, _) = try await Self.connected(ending: .closed(reason))

        #expect(model.bannerText == banner)
        #expect(await connection.paneTerminalInputs.isEmpty)
        #expect(await connection.paneTerminalOpenings.count == 1)
    }

    @Test("斷線後重新連線:接回同一個識別,仍不改尺寸")
    func reconnectsTheSameAgent() async throws {
        let (connection, model, _) = try await Self.connected(ending: .disconnected)
        #expect(model.bannerText == "The connection dropped. Reconnect when the app on your host is running again.")
        await connection.expectPaneTerminal(replaying: Self.fixture)
        await Self.stubAgent(Self.agent(), on: connection)

        model.reconnect()
        try await waitUntil { model.status == .connected }

        #expect(await connection.paneTerminalOpenings.map(\.target) == ["nimbus:1", "nimbus:1"])
        #expect(await connection.paneTerminalInputs.isEmpty)
    }
}

/// 主機的 pane id 是來源分頁格位的雜湊,不是 Agent 身分:換了對話就不能接,也不能把字打進去(#1607)。
@MainActor
@Suite("來源終端機認的是同一個 Agent")
struct SourceTerminalIdentityTests {
    typealias Base = SourceTerminalTests

    nonisolated static let replaced = "This tab now has a different conversation. Go back to the chat list and open it again."
    nonisolated static let gone = "This agent is no longer there. Go back to the chat list and open it again."

    struct Row: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var pinnedSession: String?
        var current: Agent?
        var expected: SourceAgentPin.Verdict
    }

    @Test("比對首次開啟記下的 Agent", arguments: [
        Row(testDescription: "同一個 session", pinnedSession: "s1", current: Base.agent(), expected: .same),
        Row(testDescription: "兩邊都沒有 session、種類與資料夾相同", pinnedSession: nil, current: Base.agent(session: nil), expected: .same),
        Row(testDescription: "兩邊都沒有 session、資料夾不同", pinnedSession: nil, current: Base.agent(session: nil, cwd: "/beans"), expected: .replaced),
        Row(testDescription: "兩邊都沒有 session、資料夾不見了", pinnedSession: nil, current: Base.agent(session: nil, cwd: nil), expected: .replaced),
        Row(testDescription: "兩邊都沒有 session、種類不同", pinnedSession: nil, current: Base.agent(session: nil, kind: "claude"), expected: .replaced),
        Row(testDescription: "session 相同、資料夾變了", pinnedSession: "s1", current: Base.agent(cwd: "/beans"), expected: .same),
        Row(testDescription: "換了 session", pinnedSession: "s1", current: Base.agent(session: "s2"), expected: .replaced),
        Row(testDescription: "session 暫時不見:等它回來", pinnedSession: "s1", current: Base.agent(session: nil), expected: .unconfirmed),
        Row(testDescription: "沒看著的期間才出現 session:無法證明是同一個", pinnedSession: nil, current: Base.agent(), expected: .replaced),
        Row(testDescription: "換了種類", pinnedSession: "s1", current: Base.agent(kind: "claude"), expected: .replaced),
        Row(testDescription: "不在清單上", pinnedSession: "s1", current: nil, expected: .gone),
        Row(testDescription: "來源沒開(沒有終端機能力):不判斷身分", pinnedSession: "s1",
            current: Base.agent(session: nil, capabilities: []), expected: .unavailable),
    ])
    func verdict(_ row: Row) {
        let pin = SourceAgentPin(Base.agent(session: row.pinnedSession))

        #expect(pin.verdict(row.current) == row.expected)
    }

    @Test("連著的時候才出現的 session 是同一個對話的,記下來;之後換了才算別的")
    func adoptsSessionWhileWatching() {
        var pin = SourceAgentPin(Base.agent(session: nil))

        pin.adoptSession(from: Base.agent(session: "s1"))

        #expect(pin.verdict(Base.agent()) == .same)
        pin.adoptSession(from: Base.agent(session: "s2"))
        #expect(pin.verdict(Base.agent(session: "s2")) == .replaced)
    }

    struct Sequence_: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var first: Agent
        var steps: [Agent]
        var interactive: Bool
        var banner: String?
    }

    nonisolated static let waiting = "Checking that this is still the same conversation. You can’t type until then."

    @Test("連著時清單依序變化:能不能打字與說什麼", arguments: [
        Sequence_(testDescription: "session 暫時不見:停止送出", first: Base.agent(), steps: [Base.agent(session: nil)],
                  interactive: false, banner: waiting),
        Sequence_(testDescription: "回來是同一個:恢復", first: Base.agent(), steps: [Base.agent(session: nil), Base.agent()],
                  interactive: true, banner: nil),
        Sequence_(testDescription: "回來是別的:換了", first: Base.agent(), steps: [Base.agent(session: nil), Base.agent(session: "s2")],
                  interactive: false, banner: replaced),
        Sequence_(testDescription: "沒有 session、資料夾換了:換了", first: Base.agent(session: nil),
                  steps: [Base.agent(session: nil, cwd: "/beans")], interactive: false, banner: replaced),
        Sequence_(testDescription: "出現 session 但資料夾也換了:換了", first: Base.agent(session: nil),
                  steps: [Base.agent(cwd: "/beans")], interactive: false, banner: replaced),
    ])
    func sequence(_ row: Sequence_) async throws {
        let (connection, model, _) = try await Base.connected(agent: row.first)

        for step in row.steps {
            if step != row.first { await Base.stubAgent(step, on: connection) }
            await model.agentDidChange(step)
        }
        model.press(.enter)

        #expect(model.isInteractive == row.interactive)
        #expect(model.bannerText == row.banner)
    }

    @Test("重新連線時 session 暫時不見:先不接,仍可再試")
    func reconnectWaitsForTheSession() async throws {
        let (connection, model, _) = try await Base.connected(ending: .disconnected)
        await connection.expectPaneTerminal(replaying: Base.fixture)
        await Base.stubAgent(Base.agent(session: nil), on: connection)

        model.reconnect()
        try await waitUntil { model.status == .disconnected }

        #expect(model.canReconnect)
        #expect(await connection.paneTerminalOpenings.count == 1)
    }

    @Test("重新連線前先比對最新快照:不是同一個就不接", arguments: [
        ("別的對話", Optional(Base.agent(session: "s2")), replaced),
        ("不在了", nil, gone),
    ])
    func reconnectRefusesOthers(_ name: String, current: Agent?, banner: String) async throws {
        let (connection, model, _) = try await Base.connected(ending: .disconnected)
        await connection.expectPaneTerminal(replaying: Base.fixture)
        await Base.stubAgent(current, on: connection)

        model.reconnect()
        try await waitUntil { model.bannerText == banner }

        #expect(model.bannerText == banner)
        #expect(!model.canReconnect)
        #expect(await connection.paneTerminalOpenings.count == 1)
    }

    @Test("連著時快照顯示換了對話:停止輸入並放開")
    func replacedWhileConnected() async throws {
        let (connection, model, _) = try await Base.connected()

        await Base.stubAgent(Base.agent(session: "s2"), on: connection)

        await model.agentDidChange(Base.agent(session: "s2"))
        model.press(.enter)
        model.type(Data("x".utf8))
        await model.released()

        #expect(model.bannerText == Self.replaced)
        #expect(!model.isInteractive)
        #expect(!model.canReconnect)
        #expect(await connection.paneTerminalInputs.isEmpty)
        #expect(await connection.paneTerminalReleaseCount >= 1)
    }

    @Test("連著時來源暫時沒開、或首次還沒有 session 後來才有:不中斷", arguments: [
        (Base.agent(), Base.agent(session: nil, capabilities: [])),
        (Base.agent(session: nil), Base.agent()),
    ])
    func keepsConnected(first: Agent, later: Agent) async throws {
        let (connection, model, _) = try await Base.connected(agent: first)
        await Base.stubAgent(later, on: connection)

        await model.agentDidChange(later)

        #expect(model.isInteractive)
    }

    @Test("主機回找不到或已結束:最新快照仍是同一個 Agent 才給重新連線", arguments: [
        (TerminalCloseReason.notFound, Optional(Base.agent()), true),
        (.exited, Base.agent(), true),
        (.exited, Base.agent(session: "s2"), false),
        (.notFound, nil, false),
        (.notFound, Base.agent(capabilities: []), false),
    ])
    func reconnectAfterTheSourceRestarted(reason: TerminalCloseReason, current: Agent?, offered: Bool) async throws {
        let (_, model, _) = try await Base.connected(ending: .closed(reason), later: [current])

        try await waitUntil { model.canReconnect == offered && model.status != .connecting }

        #expect(model.canReconnect == offered)
    }

    @Test("清單是舊的、最新快照仍是同一個:不動手")
    func staleListValueIsConfirmed() async throws {
        let (connection, model, _) = try await Base.connected()
        await Base.stubAgent(Base.agent(), on: connection)

        await model.agentDidChange(Base.agent(session: nil))

        #expect(model.isInteractive)
        #expect(await connection.unmetStubs.isEmpty)
    }

    @Test("斷線期間才出現的 session 沒看著:接回時不認")
    func sessionAppearingWhileDisconnectedIsNotAdopted() async throws {
        let (connection, model, _) = try await Base.connected(ending: .disconnected, agent: Base.agent(session: nil))
        await Base.stubAgent(Base.agent(), on: connection)

        await model.agentDidChange(Base.agent())

        #expect(model.bannerText == Self.replaced)
        #expect(!model.canReconnect)
    }

    @Test("畫面晚接上或重建:接上時補送目前的來源格數")
    func lateRendererGetsTheGrid() async throws {
        let (_, model, recorder) = try await Base.connected()
        try await waitUntil { recorder.items.count >= 2 }
        let first = recorder.items.first
        let late = Base.Recorder()

        model.attachSourceGrid { late.items.append(.grid($0)) }

        #expect(late.items.first == first)
    }

    @Test("herdr 的 Pane 不讀快照比對")
    func deviceOwnedSkipsTheCheck() async throws {
        let (connection, model, _) = try await Base.connected(.deviceOwned)

        await model.agentDidChange(nil)

        #expect(model.isInteractive)
        #expect(await connection.unmetStubs == ["session.snapshot"])
    }
}

/// 只有終端機的來源對話不讀快照,標題要在打開時就有(#1607)。
@MainActor
@Suite("來源對話打開時的標題")
struct SourceConversationTitleTests {
    @Test("列表已看到的來源對話:打開就有標題;herdr 照舊等快照", arguments: [true, false])
    func title(isSource: Bool) {
        let agent = Agent(
            paneID: "nimbus:1", workspaceID: nil, kind: "claude", status: .idle, titleIsDefault: false, userTitle: "Seed list",
            source: isSource ? ConversationSource(id: "nimbus", name: "Nimbus", capabilities: [.terminal]) : nil)
        let connection = FakeHostConnection()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: "nimbus:1",
            knownSessionID: nil, knownAgent: agent, cache: InMemoryConversationCache())

        #expect(model.title == (isSource ? "Seed list" : ""))
    }
}

/// 主機能把來源的終端機排成手機的寬度(`agent_terminal_fit`):畫面行為和 herdr 的終端機一致;認人與唯讀照舊(#1712)。
@MainActor
@Suite("來源終端機排成手機尺寸")
struct SourceTerminalFitTests {
    typealias Base = SourceTerminalTests

    static func connected(
        readOnly: Bool = false, replay: FakeHostConnection.PaneTerminalReplayStub? = nil, ending: PaneTerminalEvent? = nil
    ) async throws -> (FakeHostConnection, PaneTerminalModel, Base.Recorder) {
        let connection = FakeHostConnection()
        await connection.setAdvertisedFeatures([.agentTerminalFit])
        await Base.stubAgent(Base.agent(), on: connection)
        await connection.expectPaneTerminal(replaying: Base.fixture, readOnly: readOnly, replay: replay, ending: ending)
        // 只讓改尺寸的去抖到期,其他等待(捲動拍子、重播期限)不到。
        let (model, recorder) = Base.model(connection, sleeper: RecordingSleeper(fires: { $0 == .zero }))
        model.viewDidResize(columns: 30, rows: 50)
        try await waitUntil { recorder.items.contains(.output) && (ending == nil || model.status != .connected) }
        return (connection, model, recorder)
    }

    @Test("主機能力的名稱")
    func capabilityName() {
        #expect(HostServiceFeature.agentTerminalFit.capabilityName == "agent_terminal_fit")
    }

    @Test("以手機的格數接上,不照來源的欄列數畫")
    func opensWithDeviceGrid() async throws {
        let (connection, _, recorder) = try await Self.connected()

        #expect(await connection.paneTerminalOpenings.map { [$0.columns, $0.rows] } == [[30, 50]])
        #expect(!recorder.items.contains { $0 != .output })
    }

    @Test("格數變了(旋轉、捏合字級)要求主機改尺寸")
    func resizes() async throws {
        let (connection, model, _) = try await Self.connected()

        model.viewDidResize(columns: 60, rows: 20)
        await model.pendingResize?.wait()
        try await waitUntil { await !connection.paneTerminalInputs.isEmpty }

        #expect(await connection.paneTerminalInputs == [.resize(columns: 60, rows: 20)])
    }

    @Test("放開控制後回來,以手機目前的格數重新接上")
    func releasesAndResumes() async throws {
        let (connection, model, _) = try await Self.connected()
        model.viewDidResize(columns: 60, rows: 20)
        await model.pendingResize?.wait()
        model.hangUp()
        await model.released()
        #expect(await connection.paneTerminalReleaseCount >= 1)
        await connection.expectPaneTerminal(replaying: Base.fixture)
        await Base.stubAgent(Base.agent(), on: connection)

        model.resume()
        try await waitUntil { model.status == .connected }

        #expect(await connection.paneTerminalOpenings.map { [$0.columns, $0.rows] } == [[30, 50], [60, 20]])
    }

    @Test("一般畫面手機自己捲;程式接手捲動時送給主機", arguments: [
        (false, false, false), (true, false, true), (false, true, true),
    ])
    func scrolling(alternateScreen: Bool, mouseReporting: Bool, remote: Bool) async throws {
        let (connection, model, _) = try await Self.connected()

        model.setTerminalModes(alternateScreen: alternateScreen, mouseReporting: mouseReporting)

        #expect(model.usesRemoteScroll == remote)
        #expect(model.scrollsPagesLocally == !remote)
        model.scroll(.up, rows: 1, column: 2, row: 3)
        model.scrollPage(.down, rows: 20)
        model.press(.escape)
        try await waitUntil { await connection.paneTerminalInputs.contains(.bytes(Data([0x1B]))) }
        let sent: [TerminalInput] = remote
            ? [.scroll(.up, lines: 1, column: 2, row: 3), .scroll(.down, lines: 20, column: 0, row: 0, source: .pageKey)] : []
        #expect(await connection.paneTerminalInputs == sent + [.bytes(Data([0x1B]))])
    }

    @Test("唯讀裝置不改尺寸,照來源的欄列數看")
    func readOnlyKeepsSourceGrid() async throws {
        let (connection, model, recorder) = try await Self.connected(readOnly: true)

        model.viewDidResize(columns: 60, rows: 20)
        model.setTerminalModes(alternateScreen: false, mouseReporting: true)
        model.hangUp()
        await model.released()

        #expect(recorder.items.first == .grid(try Base.sourceGrid))
        #expect(!model.hasScheduledResize)
        #expect(!model.usesRemoteScroll)
        #expect(await connection.paneTerminalInputs.isEmpty)
    }

    @Test("唯讀以外的說明照舊用來源的白話")
    func keepsSourceBanners() async throws {
        let (_, model, _) = try await Self.connected(ending: .closed(.exited))

        #expect(model.bannerText == "This agent’s terminal has closed.")
    }

    @Test("主機拒絕開啟:立刻說明原因,不是連線中斷", arguments: [
        (HostServiceError.agentSourceUnavailable(message: "x"), HostErrorText.message(for: HostServiceError.agentSourceUnavailable(message: "x"))),
    ])
    func openRefusedBySource(error: HostServiceError, banner: String) async throws {
        try await expectRefusal(error, banner: banner)
    }

    @Test("這段對話沒有終端機可開:立刻說明")
    func openUnsupported() async throws {
        try await expectRefusal(
            HerdrError.herdr(code: "agent_action_unsupported", message: "x"),
            banner: "This terminal can’t be opened. It may have already ended.")
    }

    private func expectRefusal(_ error: any Error, banner: String) async throws {
        let connection = FakeHostConnection()
        await connection.setAdvertisedFeatures([.agentTerminalFit])
        await Base.stubAgent(Base.agent(), on: connection)
        await connection.failPaneTerminal(with: error)
        let (model, _) = Base.model(connection)

        model.viewDidResize(columns: 30, rows: 50)
        try await waitUntil { model.status != .connecting }

        #expect(model.status == .unavailable(banner))
        #expect(model.bannerText == banner)
    }

    @Test("打開時清單上已沒有終端機:立刻說明,不開連線")
    func alreadyEnded() async throws {
        let connection = FakeHostConnection()
        await Base.stubAgent(Base.agent(capabilities: [.read]), on: connection)
        let (model, _) = Base.model(connection)

        model.viewDidResize(columns: 30, rows: 50)
        try await waitUntil { model.status != .connecting }

        #expect(model.bannerText == "This terminal can’t be opened. It may have already ended.")
        #expect(await connection.paneTerminalOpenings.isEmpty)
    }
}
