import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// 「無法更新對話，正在重試…」要留下原因(只有錯誤類別與代碼，不含內容):
/// 橫幅本身不說原因，之前發生時從裝置紀錄看不出是逾時、斷線還是讀不懂的回應。
@MainActor
@Suite("讀取對話失敗的診斷")
struct ConversationReadFailureDiagnosticsTests {
    @Test("讀取失敗：顯示讀取失敗橫幅，並記一筆診斷事件(錯誤類別與代碼)")
    func recordsReadFailureCause() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        let channel = ConversationChannelSource.channel(connection)
        await channel.setOpenError(HostServiceError.unexpectedResponse)
        let recorded = Mutex<[DiagnosticEvent]>([])
        let events = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { event in recorded.withLock { $0.append(event) } })
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: ConversationChannelSource.reader(channel),
            paneID: ConversationChannelSource.paneID, knownSessionID: ConversationChannelSource.sessionID,
            cache: InMemoryConversationCache(), clock: TestClock().clock,
            links: .init(diagnosticEvents: events))

        await model.poll()
        await events.flush()

        #expect(model.banner == .readFailed)
        #expect(recorded.withLock { $0 } == [.conversationRead(error: "HostServiceError.unexpectedResponse")])

        // 每 2 秒重試仍是同一個原因：不再記(診斷檔不被重試洗掉)。
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await model.poll()
        await events.flush()
        #expect(recorded.withLock { $0 }.count == 1)

        // 原因換了：再記一筆。
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await channel.setOpenError(HostServiceError.connectionLost)
        await model.poll()
        await events.flush()
        #expect(recorded.withLock { $0 }.last == .conversationRead(error: "HostServiceError.connectionLost"))
        #expect(recorded.withLock { $0 }.count == 2)
    }

    @Test("診斷檔只有固定代碼：類別 conversation、代碼 read_failed、原因是錯誤種類")
    func diagnosticRecordHasOnlyCodes() {
        let record = DiagnosticEvents.record(
            for: .conversationRead(error: "HostCommandError.deadlineExceeded"), at: Date(timeIntervalSince1970: 0), ordinals: HostOrdinals())
        #expect(record == DiagnosticEventRecord(
            at: Date(timeIntervalSince1970: 0), category: "conversation", code: "read_failed", reason: "HostCommandError.deadlineExceeded"))
    }

    private static func model(
        _ connection: FakeHostConnection, _ channel: ConversationChannelSource.Channel, events: DiagnosticEvents
    ) -> ConversationModel {
        ConversationModel(
            client: HerdrClient(connection: connection), transcripts: ConversationChannelSource.reader(channel),
            paneID: ConversationChannelSource.paneID, knownSessionID: ConversationChannelSource.sessionID,
            cache: InMemoryConversationCache(), clock: TestClock().clock, links: .init(diagnosticEvents: events))
    }

    @Test("invalidReference:診斷記固定代碼說明是哪個檢查(主機不認得路徑),不記路徑")
    func invalidReferenceRecordsFixedCheckCode() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        let channel = ConversationChannelSource.channel(connection)
        await channel.setOpenError(TranscriptReadError.invalidReference)
        let recorded = Mutex<[DiagnosticEvent]>([])
        let events = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { event in recorded.withLock { $0.append(event) } })
        let model = Self.model(connection, channel, events: events)

        await model.poll()
        await events.flush()

        #expect(recorded.withLock { $0 } == [.conversationRead(error: "TranscriptReferenceFailure.notLocated")])
    }

    @Test("下拉重新載入後仍讀不到:橫幅換成「還是連不上,稍後再試」,不是同一句重試中")
    func reloadThatStillFailsShowsRefreshFailed() async throws {
        let connection = FakeHostConnection()
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        let channel = ConversationChannelSource.channel(connection)
        await channel.setOpenError(HostServiceError.connectionLost)
        let events = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { _ in })
        let model = Self.model(connection, channel, events: events)
        await model.poll()
        #expect(model.banner == .readFailed)

        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await model.reload()
        #expect(model.banner == .refreshFailed)

        await channel.setOpenError(nil)
        await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
        await model.reload()
        #expect(model.banner == nil)
    }
}
