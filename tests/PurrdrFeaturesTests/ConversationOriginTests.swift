import Foundation
@testable import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 這段聊天從哪裡來的依序來源:快照 → 列表看到的 Agent → 快取記住的;都沒有就是未知(#1602)。
@MainActor
@Suite("聊天來源:快照、列表、快取")
struct ConversationOriginTests {
    private static let paneID = "n:chat-1"
    private nonisolated static let readOnlySource = ConversationSource(id: "nimbus", name: "Nimbus", capabilities: [.read])
    private nonisolated static let sendingSource = ConversationSource(id: "nimbus", name: "Nimbus", capabilities: [.read, .send])

    enum Cache: Sendable { case none, herdr, source }

    struct Row: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var cache: Cache = .none
        var known: ConversationSource??
        var snapshot: ConversationSource??
        var expected: ConversationOrigin?
        /// 快取裡的 session 還綁著(真的 session id):其他來源才排得進「做完再送」。
        var hasSession = false
    }

    nonisolated static let rows: [Row] = [
        Row(testDescription: "全無", expected: nil),
        Row(testDescription: "快取 herdr(含舊格式)", cache: .herdr, expected: .herdr),
        Row(testDescription: "快取來源", cache: .source, expected: .source(readOnlySource)),
        Row(testDescription: "列表蓋過快取", cache: .herdr, known: .some(sendingSource), expected: .source(sendingSource)),
        Row(testDescription: "列表是 herdr", cache: .source, known: .some(nil), expected: .herdr),
        Row(testDescription: "快照蓋過列表與快取", cache: .source, known: .some(readOnlySource), snapshot: .some(nil), expected: .herdr),
        Row(testDescription: "快照是來源", cache: .herdr, known: .some(nil), snapshot: .some(sendingSource), expected: .source(sendingSource),
            hasSession: true),
    ]

    private static func agent(_ source: ConversationSource?) -> Agent {
        Agent(paneID: paneID, workspaceID: nil, kind: "claude", status: .idle, source: source)
    }

    private static func cached(_ source: ConversationSource?) -> CachedConversation {
        CachedConversation(
            sessionID: "s-1", messages: ConversationOpenGateTests.cachedMessages, metadata: TranscriptMetadata(), path: nil, cursor: 0,
            windowStart: 0, source: source)
    }

    private static func model(
        fake: FakeHostConnection, cache: InMemoryConversationCache, known: Agent? = nil, git: FakeGitChanges? = nil
    ) -> ConversationModel {
        ConversationModel(
            client: HerdrClient(connection: fake), transcripts: TranscriptReader(connection: fake), paneID: paneID,
            knownSessionID: nil, knownAgent: known, cache: cache, clock: TestClock().clock, links: .init(gitChanges: git))
    }

    @Test("依序決定來源", arguments: rows)
    func resolution(_ row: Row) async {
        let fake = FakeHostConnection()
        let cache = InMemoryConversationCache()
        switch row.cache {
        case .none: break
        case .herdr: await cache.save(Self.cached(nil), chatKey: Self.paneID)
        case .source: await cache.save(Self.cached(Self.readOnlySource), chatKey: Self.paneID)
        }
        let model = Self.model(fake: fake, cache: cache, known: row.known.map { Self.agent($0) })
        await model.restoreFromCache()
        if let snapshot = row.snapshot {
            await fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.agent(snapshot)]))
            await model.poll()
        }

        #expect(model.features == ConversationFeatures(origin: row.expected, supportsAttachments: false, hasSession: row.hasSession))
    }

    @Test("快取的 JSON 沒有來源欄位(舊格式)就是 herdr")
    func legacyCacheDecodes() throws {
        let data = try JSONEncoder().encode(Self.cached(nil))
        #expect(!String(decoding: data, as: UTF8.self).contains("\"source\""))
        #expect(try JSONDecoder().decode(CachedConversation.self, from: data).source == nil)
    }

    @Test("寫進快取時帶著來源")
    func cacheRemembersSource() async {
        let fake = FakeHostConnection()
        let host = ConversationHostReferenceTests.ReferenceHost(base: fake, openPages: [
            .init(reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        ])
        let cache = InMemoryConversationCache()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [
            Agent(paneID: Self.paneID, workspaceID: nil, kind: "claude", status: .idle, conversationReference: "ref-1",
                  source: Self.readOnlySource)
        ]))
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: Self.paneID,
            knownSessionID: nil, cache: cache, clock: TestClock().clock)

        await model.poll()

        #expect(await cache.load(chatKey: Self.paneID)?.source == Self.readOnlySource)
    }

    @Test("未知時打的草稿,知道是不能送的聊天後輸入列收起、草稿不丟")
    func draftSurvives() async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.agent(Self.readOnlySource)]))
        let model = Self.model(fake: fake, cache: InMemoryConversationCache())
        #expect(model.features.composer)
        #expect(!model.canReply)
        model.draft = "half a thought"

        await model.poll()

        #expect(!model.features.composer)
        #expect(model.draft == "half a thought")
    }

    @Test("來源聊天不讀 Git 狀態")
    func sourceSkipsGit() async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [
            Agent(paneID: Self.paneID, workspaceID: nil, kind: "claude", status: .idle, cwd: "/Users/demo/p", source: Self.readOnlySource)
        ]))
        let git = FakeGitChanges(status: GitWorkingTreeStatus(branch: nil, files: []), diffs: GitDiffSet(files: [], truncated: false))
        let model = Self.model(fake: fake, cache: InMemoryConversationCache(), git: git)
        await model.poll()

        await model.refreshGitMenu()

        #expect(await git.requests.isEmpty)
    }
}
