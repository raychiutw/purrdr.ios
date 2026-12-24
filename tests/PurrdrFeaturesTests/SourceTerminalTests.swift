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

    /// 畫面收到的東西,依送達順序:格數一定要在那批 bytes 之前。
    final class Recorder {
        enum Item: Equatable { case grid(TerminalGrid), output }
        var items: [Item] = []
    }

    static func model(
        _ connection: FakeHostConnection, sizing: TerminalSizing = .sourceOwned
    ) -> (PaneTerminalModel, Recorder) {
        let model = PaneTerminalModel(
            client: PaneTerminalClient(connection: connection), paneID: "nimbus:1", title: "Seed list", sizing: sizing,
            resizeDebounce: .zero, sleep: RecordingSleeper().sleep)
        let recorder = Recorder()
        model.attachSourceGrid { recorder.items.append(.grid($0)) }
        model.attach { _ in recorder.items.append(.output) }
        model.attachReplayRenderer { _ in recorder.items.append(.output) }
        return (model, recorder)
    }

    static func connected(
        _ sizing: TerminalSizing = .sourceOwned, readOnly: Bool = false, replay: FakeHostConnection.PaneTerminalReplayStub? = nil,
        ending: PaneTerminalEvent? = nil
    ) async -> (FakeHostConnection, PaneTerminalModel, Recorder) {
        let connection = FakeHostConnection()
        await connection.expectPaneTerminal(replaying: fixture, readOnly: readOnly, replay: replay, ending: ending)
        let (model, recorder) = model(connection, sizing: sizing)
        model.viewDidResize(columns: 30, rows: 50)
        await PaneTerminalModelTests.eventually { recorder.items.contains(.output) && (ending == nil || model.status != .connected) }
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
        let (_, _, recorder) = await Self.connected()

        #expect(recorder.items.first == .grid(try Self.sourceGrid))
        #expect(recorder.items.filter { $0 != .output }.count == 1)
    }

    @Test("手機持有尺寸(herdr)不回報主機的格數")
    func deviceOwnedHasNoSourceGrid() async {
        let (_, _, recorder) = await Self.connected(.deviceOwned)

        #expect(!recorder.items.contains { $0 != .output })
    }

    @Test("看與輸入都不要求改尺寸、不送捲動;按鍵照送")
    func neverResizesOrScrolls() async {
        let (connection, model, _) = await Self.connected()

        model.viewDidResize(columns: 60, rows: 20)
        #expect(!model.hasScheduledResize)
        model.scroll(.up, rows: 3, column: 0, row: 0)
        model.jumpToLatest()
        model.press(.escape)
        await PaneTerminalModelTests.eventually { await !connection.paneTerminalInputs.isEmpty }

        #expect(await connection.paneTerminalInputs == [.bytes(Data([0x1B]))])
        #expect(!model.usesRemoteScroll)
    }

    @Test("alternate screen 的實體 Page 鍵:送按鍵,不送捲動訊息")
    func pageKeyOnAlternateScreen() async {
        let (connection, model, _) = await Self.connected()
        #expect(model.scrollsPagesLocally)
        model.setProgramHandlesScroll(true)

        #expect(!model.scrollsPagesLocally)
        model.scrollPage(.up, rows: 20)
        model.scrollPage(.down, rows: 20)
        await PaneTerminalModelTests.eventually { await connection.paneTerminalInputs.count == 2 }

        #expect(await connection.paneTerminalInputs == [.bytes(Data("\u{1B}[5~".utf8)), .bytes(Data("\u{1B}[6~".utf8))])
    }

    @Test("唯讀裝置只能看")
    func readOnly() async {
        let (connection, model, _) = await Self.connected(readOnly: true)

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
        let (_, _, recorder) = await Self.connected(replay: .content(replay))

        await PaneTerminalModelTests.eventually { recorder.items.filter { $0 == .output }.count >= 2 }
        #expect(recorder.items.first == .grid(TerminalGrid(columns: 160, rows: 45)))
        #expect(recorder.items.contains(.grid(try Self.sourceGrid)))
    }

    @Test("沒有主機的 pane.read 可問:選取文字用本機緩衝")
    func selectTextUsesLocalBuffer() async {
        let (_, model, _) = await Self.connected()

        #expect(model.textSource == .localBuffer)
    }

    @Test("沒有重播時不宣稱「已到最早的記錄」")
    func noEarliestClaimWithoutReplay() async {
        let (_, model, _) = await Self.connected()

        model.setReachedEarliestHistory(true)

        #expect(!model.reachedEarliestHistory)
    }

    @Test("結束時用白話說明,不提 Pane,也不自動重送", arguments: [
        (TerminalCloseReason.notFound, "This agent is no longer there. Go back to the chat list and open it again."),
        (.exited, "This agent’s terminal has closed."),
        (.unknown, "The connection ended and the reason isn’t known. What you typed last may not have arrived, so check the screen after reconnecting."),
    ])
    func plainBanners(reason: TerminalCloseReason, banner: String) async {
        let (connection, model, _) = await Self.connected(ending: .closed(reason))

        #expect(model.bannerText == banner)
        #expect(await connection.paneTerminalInputs.isEmpty)
        #expect(await connection.paneTerminalOpenings.count == 1)
    }

    @Test("斷線後重新連線:接回同一個識別,仍不改尺寸")
    func reconnectsTheSameAgent() async {
        let (connection, model, _) = await Self.connected(ending: .disconnected)
        #expect(model.bannerText == "The connection dropped. Reconnect when the app on your computer is running again.")
        await connection.expectPaneTerminal(replaying: Self.fixture)

        model.reconnect()
        await PaneTerminalModelTests.eventually { model.status == .connected }

        #expect(await connection.paneTerminalOpenings.map(\.target) == ["nimbus:1", "nimbus:1"])
        #expect(await connection.paneTerminalInputs.isEmpty)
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
