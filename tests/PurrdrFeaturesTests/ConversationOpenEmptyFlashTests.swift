import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import Testing

/// 點進聊天:骨架收起後,只有主機確認對話是空的才說「沒有訊息」。
/// 每個案例由假主機指定回應順序,時間由 `TestClock` 控制。
@MainActor
@Suite("進入聊天:還沒確認是空的就不說沒有訊息")
struct ConversationOpenEmptyFlashTests {
    typealias W = ConversationWorkingOpenTests

    nonisolated static let message =
        #"{"id":"m1","role":"user","isSidechain":false,"parts":[{"type":"text","text":"你好"}]}"#

    struct Rig {
        let model: ConversationModel
        let clock: TestClock

        /// 沒有內容、畫面是說明文字而不是骨架時,說的是哪一種。
        @MainActor var saysNoMessages: Bool {
            ConversationListContentBuilder.isEmptyState(model) && !model.showsOpenSkeleton
                && model.phase == .ready && model.emptyHistory == .confirmed
        }
        @MainActor var showsSkeleton: Bool { ConversationListContentBuilder.isEmptyState(model) && model.showsOpenSkeleton }

        /// 點進聊天、讀第一輪,並過了最短顯示時間。
        @MainActor func open() async {
            model.beginOpen()
            await model.restoreFromCache()
            await model.poll()
            clock.advance(by: 0.15)
            model.openTick()
        }
    }

    enum OpenReply { case page(HostServiceProtocol.ConversationPage), error(HostServiceProtocol.ErrorCode) }

    /// `opens`:第幾次(從 0 起)`conversation.open` 怎麼回;`older`:第幾次往前讀的回應。
    static func rig(
        opens: @escaping @Sendable (Int) -> OpenReply,
        older: @escaping @Sendable (Int) -> OpenReply = { _ in .page(.init(reset: false, messages: [])) },
        lists: @escaping @Sendable (Int) -> Bool = { _ in true }, hasSession: Bool = true, cachesEmptyChat: Bool = false
    ) async throws -> Rig {
        let seed = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        var recorded = try await HerdrClient(connection: seed.connection()).snapshot()
        if !hasSession {
            for index in recorded.agents.indices where recorded.agents[index].paneID == W.paneID { recorded.agents[index].session = nil }
        }
        let snapshot = recorded
        let cache = InMemoryConversationCache()
        if cachesEmptyChat {
            await cache.save(
                CachedConversation(sessionID: W.sessionID, messages: [], metadata: TranscriptMetadata(), path: W.path, cursor: 0, windowStart: 0),
                chatKey: W.paneID)
        }
        let counts = Mutex((opens: 0, older: 0, lists: 0))
        let service = InMemoryHostService(herdrVersion: snapshot.version, features: ["conversation_channel"]) { message in
            switch message {
            case .agentsList(let request):
                let index = counts.withLock { count in defer { count.lists += 1 }; return count.lists }
                guard lists(index) else { return [.errorMessage(.init(requestId: request.requestId, code: .herdrUnavailable, message: "test"))] }
                return [.agentsListResult(.init(requestId: request.requestId, snapshot: snapshot))]
            case .transcriptLocate(let locate):
                return [.transcriptLocateResult(.init(requestId: locate.requestId, path: W.path, size: 100))]
            case .conversationOpen(let request):
                let index = counts.withLock { count in defer { count.opens += 1 }; return count.opens }
                switch opens(index) {
                case .page(let page):
                    return [.conversationOpenResult(.init(requestId: request.requestId, streamId: request.streamId, page: page))]
                case .error(let code):
                    return [.errorMessage(.init(requestId: request.requestId, code: code, message: "test"))]
                }
            case .conversationOlder(let request):
                let index = counts.withLock { count in defer { count.older += 1 }; return count.older }
                switch older(index) {
                case .page(let page): return [.conversationOlderResult(.init(requestId: request.requestId, page: page))]
                case .error(let code): return [.errorMessage(.init(requestId: request.requestId, code: code, message: "test"))]
                }
            default:
                return InMemoryHostService.rejectsUnhandled(message)
            }
        }
        let connection = service.connection()
        let clock = TestClock()
        let model = ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection), paneID: W.paneID,
            knownSessionID: W.sessionID, cache: cache, clock: clock.clock, sleep: RecordingSleeper().sleep)
        return Rig(model: model, clock: clock)
    }

    nonisolated static let full = HostServiceProtocol.ConversationPage(reset: true, messages: [message], cursor: "c1")

    nonisolated static let emptyWithOlder = HostServiceProtocol.ConversationPage(reset: true, messages: [], cursor: "c1", olderCursor: "o1")

    @Test("第一次讀對話失敗、下一輪讀到:中間保持骨架,仍可以送出")
    func readFailureKeepsSkeleton() async throws {
        let rig = try await Self.rig(opens: { $0 == 0 ? .error(.herdrUnavailable) : .page(Self.full) })
        await rig.open()
        #expect(rig.model.banner == .readFailed)
        #expect(!rig.model.isHoldingForOpen, "準備已結束:核准卡這類不靠對話紀錄的內容照常顯示")
        #expect(rig.showsSkeleton)
        #expect(!rig.saysNoMessages)
        #expect(rig.model.phase == .ready, "對話紀錄讀不到不擋送出")
        await rig.model.poll()
        #expect(!rig.model.items.isEmpty)
        #expect(!rig.model.showsOpenSkeleton)
    }

    @Test("讀取失敗後又連不上主機:保持骨架並提供重試,不說沒有訊息")
    func offlineAfterReadFailureKeepsSkeleton() async throws {
        let rig = try await Self.rig(opens: { _ in .error(.herdrUnavailable) }, lists: { $0 == 0 })
        await rig.open()
        #expect(!rig.model.showsOpenFailure, "還連得上主機")
        await rig.model.poll()
        #expect(rig.model.isOffline)
        #expect(rig.showsSkeleton)
        #expect(rig.model.showsOpenFailure)
    }

    @Test("最近的視窗與補讀的一頁都沒有訊息、前面還有:自己往前讀到有訊息為止")
    func emptyWindowReadsUntilFirstMessage() async throws {
        let rig = try await Self.rig(
            opens: { _ in .page(Self.emptyWithOlder) },
            older: { $0 < 2 ? .page(.init(reset: false, messages: [], olderCursor: "o\($0 + 2)")) : .page(.init(reset: false, messages: [Self.message])) })
        await rig.open()
        #expect(!rig.model.items.isEmpty)
        #expect(!rig.model.showsOpenSkeleton)
    }

    @Test("往前讀失敗、還不知道有沒有訊息:保持骨架,下一輪接著讀")
    func olderFailureKeepsSkeleton() async throws {
        let rig = try await Self.rig(
            opens: { _ in .page(Self.emptyWithOlder) },
            older: { switch $0 {
            case 0: .page(.init(reset: false, messages: [], olderCursor: "o2"))
            case 1: .error(.herdrUnavailable)
            default: .page(.init(reset: false, messages: [Self.message]))
            } })
        await rig.open()
        #expect(rig.showsSkeleton)
        await rig.model.poll()
        #expect(!rig.model.items.isEmpty)
    }

    @Test("往前讀到最前面都沒有訊息:才說沒有訊息")
    func emptyToTheStartSaysNoMessages() async throws {
        let rig = try await Self.rig(
            opens: { _ in .page(Self.emptyWithOlder) },
            older: { $0 == 0 ? .page(.init(reset: false, messages: [], olderCursor: "o2")) : .page(.init(reset: false, messages: [])) })
        await rig.open()
        #expect(rig.saysNoMessages)
    }

    @Test("主機確認對話是空的:說沒有訊息")
    func confirmedEmptyChatSaysSo() async throws {
        let rig = try await Self.rig(opens: { _ in .page(.init(reset: true, messages: [], cursor: "c1")) })
        await rig.open()
        #expect(rig.saysNoMessages)
        #expect(!rig.showsSkeleton)
    }

    @Test("讀不了而且重試也不會變(太大):不說沒有訊息,也不一直畫骨架")
    func unavailableHistoryIsNeitherEmptyNorLoading() async throws {
        let rig = try await Self.rig(opens: { _ in .error(.transcriptTooLarge) })
        await rig.open()
        #expect(rig.model.emptyHistory == .unavailable)
        #expect(!rig.showsSkeleton)
        #expect(!rig.saysNoMessages)
    }

    @Test("手機只存了空的快取、主機還沒回報 session:說正在準備,骨架不會一直留著")
    func emptyCacheDoesNotKeepSkeletonForever() async throws {
        let rig = try await Self.rig(opens: { _ in .page(Self.full) }, hasSession: false, cachesEmptyChat: true)
        await rig.open()
        #expect(rig.model.phase == .waitingForSession)
        #expect(!rig.showsSkeleton)
    }

    @Test("手機只存了空的快取、第一次讀失敗:保持骨架")
    func emptyCacheIsNotConfirmation() async throws {
        let rig = try await Self.rig(opens: { _ in .error(.herdrUnavailable) }, cachesEmptyChat: true)
        await rig.open()
        #expect(rig.showsSkeleton)
    }
}
