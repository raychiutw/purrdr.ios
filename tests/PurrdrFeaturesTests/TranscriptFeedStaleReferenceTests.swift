import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// #1201:主機服務只讓「這條連線定位過」的對話紀錄被讀(`transcript_not_allowed` → `invalidReference`)。
/// 連線重建(切到中繼、重新連線)後,聊天手上的舊路徑會被拒;聊天要放掉舊路徑、重新定位,不能卡在「無法更新對話」。
@MainActor
@Suite("對話紀錄來源:連線重建後的舊參考")
struct TranscriptFeedStaleReferenceTests {
    typealias Page = HostServiceProtocol.ConversationPage

    /// 扮演主機:只有「這條連線定位過」的路徑才開得了聊天通道;`dropConnection()` 模擬連線重建(主機端記的定位全忘)。
    actor LocatedOnlyChannel: ForwardingHostConnection, ConversationChannel {
        nonisolated let base: any HostConnection
        private var located: Set<String> = []
        private(set) var locateCount = 0
        private(set) var opens = 0
        private var continuation: AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.Continuation?

        init(base: any HostConnection) { self.base = base }

        func dropConnection() {
            located = []
            continuation?.finish()
            continuation = nil
        }

        func locateTranscript(_ location: TranscriptLocation) async throws -> TranscriptFile {
            locateCount += 1
            located.insert(TranscriptFeedChannelTests.path)
            return TranscriptFile(path: TranscriptFeedChannelTests.path, size: 1)
        }

        func openConversation(_ location: ConversationLocation, limit: Int, maxBytes: Int?, cursor: String?) async throws -> ConversationStream {
            opens += 1
            guard let path = location.transcriptPath, located.contains(path) else { throw TranscriptReadError.invalidReference }
            let (updates, newContinuation) = AsyncThrowingStream<HostServiceProtocol.ConversationUpdate, any Error>.makeStream()
            continuation = newContinuation
            return ConversationStream(
                streamID: "s", page: Page(reset: true, messages: [TranscriptFeedChannelTests.json("a")], cursor: "c1"), ended: nil, updates: updates)
        }

        func closeConversation(streamID: String) async {}
        func readOlderConversation(_ location: ConversationLocation, cursor: String, limit: Int, maxBytes: Int?) async throws -> Page { Page(reset: false, messages: []) }
        func readConversationPreviews(_ entries: [HostServiceProtocol.TranscriptPreviewEntry]) async throws -> [HostServiceProtocol.ConversationPreview] { [] }
        func readConversationSubagent(
            path: String, callID: String, agentID: String?, knownChecksum: String?
        ) async throws -> HostServiceProtocol.ConversationSubagentResult { throw FakeHostConnectionError.unsupported }
        func readConversationAway(path: String, since: String, until: String?) async throws -> HostServiceProtocol.ConversationAwayResult {
            throw FakeHostConnectionError.unsupported
        }
        func readWorkflowRun(
            sessionFolder: String, runID: String, knownChecksum: String?
        ) async throws -> HostServiceProtocol.TranscriptWorkflowRunResult { throw FakeHostConnectionError.unsupported }
    }

    private static func makeFeed(_ channel: LocatedOnlyChannel) -> TranscriptFeed {
        TranscriptFeed(
            reader: TranscriptReader(connection: channel), cache: InMemoryConversationCache(), chatKey: "w1:p6",
            knownKey: .session(TranscriptFeedChannelTests.sessionID), clock: TestClock().clock,
            readLimits: { TranscriptReadLimits(openLines: 40, maxBytes: 0, emptyWindowBackfillPages: 25) }, pageLines: 200, timings: nil)
    }

    @Test("連線重建後舊路徑被拒(invalidReference):放掉路徑,下一次讀取重新定位就恢復,不卡住")
    func staleReferenceRelocatesOnNextRead() async throws {
        let channel = LocatedOnlyChannel(base: FakeHostConnection())
        let feed = Self.makeFeed(channel)
        let target = TranscriptFeedChannelTests.target()
        _ = await feed.bind(to: target)
        #expect(await feed.read(target) == .caughtUp)

        await channel.dropConnection()
        // 串流結束後下一次讀取以舊路徑重新開啟 → 主機拒絕。
        let failed = await feed.read(target)
        guard case .failed(let error) = failed, case TranscriptReferenceFailure.notLocated = error else {
            Issue.record("第一次要回報 notLocated(固定代碼),實際 \(failed)")
            return
        }

        let retried = await feed.read(target)
        #expect(retried == .caughtUp, "放掉舊路徑後要重新定位再開啟;卡在同一個壞參考就是 #1201")
        #expect(await channel.locateCount == 2)
        feed.stopFollowing()
    }
}
