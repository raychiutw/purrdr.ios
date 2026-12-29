import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// #942(spec #940 選 B):點進聊天的「準備」接到聊天 model——什麼時候送 `cacheLoaded`／`hostArrived`／`hostFailed`／`tick`,
/// 以及準備完成前列表不收到內容(骨架轉場)、準備完成時一次拿到全部內容。時間由 `TestClock` 與不會自己醒來的 `RecordingSleeper` 控制。
@MainActor
@Suite("進入聊天的準備接線")
struct ConversationOpenGateTests {
    typealias W = ConversationWorkingOpenTests

    struct Rig {
        let model: ConversationModel
        let connection: FakeHostConnection
        let clock: TestClock
    }

    static let cachedMessages = Array(Fixtures.transcriptLines()[0..<15]).flatMap(HostSideClaudeTranscript.messages(in:))

    static func rig(cached: Bool, hostReplies: Bool) async -> Rig {
        let connection = FakeHostConnection()
        if hostReplies {
            await connection.expect(.snapshot, wire: Fixtures.data("session.snapshot.ndjson"))
            await W.answering(connection)
        }
        let cache = InMemoryConversationCache()
        if cached {
            await cache.save(
                CachedConversation(
                    sessionID: W.sessionID, messages: cachedMessages, metadata: TranscriptMetadata(), path: W.path, cursor: 100, windowStart: 0),
                chatKey: W.paneID)
        }
        let clock = TestClock()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: W.paneID,
            knownSessionID: W.sessionID, cache: cache, clock: clock.clock, sleep: RecordingSleeper().sleep)
        return Rig(model: model, connection: connection, clock: clock)
    }

    @Test("還沒開始準備:列表不收到內容(骨架)")
    func holdsBeforeAnythingArrives() async {
        let rig = await Self.rig(cached: true, hostReplies: true)
        rig.model.beginOpen()
        await rig.model.restoreFromCache()
        #expect(!rig.model.items.isEmpty)
        #expect(rig.model.isHoldingForOpen, "快取好了但最短顯示時間(150 ms)與主機都還沒到")
    }

    @Test("主機先於最短顯示時間回來:到期那一刻才一次放出,內容是主機最新的")
    func hostArrivesBeforeMinimumDisplay() async {
        let rig = await Self.rig(cached: true, hostReplies: true)
        rig.model.beginOpen()
        await rig.model.restoreFromCache()
        let cachedCount = rig.model.items.count
        await rig.model.poll()
        #expect(rig.model.isHoldingForOpen, "最短顯示時間沒到,骨架不能一閃就消失")
        rig.clock.advance(by: 0.15)
        rig.model.openTick()
        #expect(!rig.model.isHoldingForOpen)
        #expect(rig.model.openPrepare.phase == .ready(.hostContent))
        #expect(rig.model.items.count > cachedCount, "放出時主機的最新內容已含在內,不是之後再 append")
    }

    @Test("主機逾時(1 秒)有快取:用快取放出,之後主機的內容照舊 append")
    func hostTimesOutWithCache() async {
        let rig = await Self.rig(cached: true, hostReplies: true)
        rig.model.beginOpen()
        await rig.model.restoreFromCache()
        rig.clock.advance(by: 1)
        rig.model.openTick()
        #expect(rig.model.openPrepare.phase == .ready(.cacheTimedOut))
        #expect(!rig.model.isHoldingForOpen)
        let cachedCount = rig.model.items.count
        await rig.model.poll()
        #expect(rig.model.items.count > cachedCount)
        #expect(rig.model.openPrepare.phase == .ready(.cacheTimedOut), "已放出就不再被主機事件改寫")
    }

    @Test("沒快取、主機逾時:仍是骨架且標示偏慢,不渲染空畫面")
    func noCacheHostSlowKeepsSkeleton() async {
        let rig = await Self.rig(cached: false, hostReplies: false)
        rig.model.beginOpen()
        await rig.model.restoreFromCache()
        rig.clock.advance(by: 1.2)
        rig.model.openTick()
        #expect(rig.model.isHoldingForOpen)
        #expect(rig.model.openPrepare.isSlow)
    }

    @Test("主機失敗且有快取:不等上限,最短顯示時間一到就用快取並顯示離線")
    func hostFailureWithCache() async {
        let rig = await Self.rig(cached: true, hostReplies: false)
        rig.model.beginOpen()
        await rig.model.restoreFromCache()
        await rig.model.poll()
        #expect(rig.model.banner == .offline)
        rig.clock.advance(by: 0.15)
        rig.model.openTick()
        #expect(rig.model.openPrepare.phase == .ready(.cacheHostFailed))
        #expect(!rig.model.isHoldingForOpen)
        #expect(!rig.model.items.isEmpty)
    }

    @Test("主機失敗且沒快取:停在骨架加錯誤,不渲染空畫面")
    func hostFailureWithoutCache() async {
        let rig = await Self.rig(cached: false, hostReplies: false)
        rig.model.beginOpen()
        await rig.model.restoreFromCache()
        await rig.model.poll()
        #expect(rig.model.openPrepare.phase == .failed)
        #expect(rig.model.isHoldingForOpen)
        #expect(rig.model.showsOpenFailure)
        #expect(ConversationListContentBuilder.placeholderTakesTouches(rig.model), "骨架上的「再試一次」要點得到")
    }
}
