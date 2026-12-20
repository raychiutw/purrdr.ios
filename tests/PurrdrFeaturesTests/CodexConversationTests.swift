import Foundation
import Synchronization
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// Codex 的對話閱讀與 slash 選單(行為規格 §4.2、F9.1、#37 G17)。【未實測】對話紀錄是依行為規格與 openai/codex
/// 原始碼撰寫的 fixture;herdr 走假主機(以錄製的 snapshot 為底，把 `w1:p6` 改成 Codex),對話紀錄腳本在本機對真實檔案執行。
@MainActor
@Suite("對話閱讀:Codex")
struct CodexConversationTests {
    static let bridge = HerdrCommand.bridge()
    static let paneID = ConversationModelTests.paneID
    static let sessionID = "0000c0de-0000-4000-8000-000000000001"
    static let rollout = ".codex/sessions/2026/11/14/rollout-2026-11-14T09-00-00-\(sessionID).jsonl"

    static func snapshot(session: [String: String]? = ["kind": "id", "value": sessionID]) -> FakeReply {
        .recorded("session.snapshot.ndjson") {
            SnapshotEdit.agent(paneID, in: &$0) {
                $0["agent"] = "codex"
                if let session {
                    $0["agent_session"] = ["source": "herdr:codex", "agent": "codex"].merging(session) { $1 }
                } else {
                    $0["agent_session"] = nil
                }
            }
        }
    }

    /// Codex 會壓縮 7 天未動的 rollout:讀不了，但不是「還沒有訊息」。
    @Test("只有壓縮過的 rollout:顯示已壓縮的標示，不當成空聊天")
    func compressedRollout() async throws {
        let setup = try ConversationModelTests.setup(transcript: nil, knownSessionID: Self.sessionID)
        try setup.shell.write(Data([0x28, 0xB5, 0x2F, 0xFD]), to: Self.rollout + ".zst")
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot())

        await setup.model.poll()

        #expect(setup.model.phase == .ready)
        #expect(setup.model.banner == .compressed)
        #expect(setup.model.items.isEmpty)
    }

    @Test("Codex 打 / 出現 Codex 自己的指令清單")
    func codexSlashMenu() async throws {
        let setup = try ConversationModelTests.setup(transcript: nil, knownSessionID: nil)
        await setup.host.bridge.expect(Self.bridge, reply: Self.snapshot(session: nil))
        await setup.model.poll()
        #expect(setup.model.phase == .waitingForSession)
        #expect(setup.model.agentKind == "codex")

        setup.model.draft = "/"
        await setup.model.slash.load()

        #expect(setup.model.slash.isVisible)
        let names = setup.model.slash.sections.flatMap(\.commands).map(\.name)
        #expect(names.contains("review"))
        #expect(names.contains("model"))
        #expect(!names.contains("imagine"))
    }

    struct HostCodexSkills: SlashDiscovering {
        var agent: String? = "codex"
        var fails = false
        struct Failure: Error {}
        func catalog(cwd: String?, transcriptPath: String?, paneID: String?) async -> SlashCatalog { .empty }
        func agentSkills(paneID: String) async throws -> AgentSkillList? {
            if fails { throw Failure() }
            return AgentSkillList(
                catalog: SlashCatalog.merged([(.user, SlashCommand(name: "imagegen", summary: "Generate images.", prefix: "$"))], isComplete: true),
                agent: agent)
        }
    }

    private func codexModel(_ discovery: HostCodexSkills, events: DiagnosticEvents? = nil) throws -> (RoutingHost, ConversationModel) {
        let shell = try LocalShellHost.temporary()
        let host = RoutingHost(shell: shell)
        let model = ConversationModel(
            client: HerdrClient(channel: host), transcripts: TranscriptReader(connection: ShellConversationConnection(host: host)), paneID: Self.paneID,
            knownSessionID: nil, cache: InMemoryConversationCache(), slashDiscovery: discovery, links: .init(diagnosticEvents: events))
        return (host, model)
    }

    @Test("Codex:主機回報的 skill 併進內建清單,項目帶 $ 前綴;選單只在打 $ 時列它")
    func codexSkillsFromHost() async throws {
        let (host, model) = try codexModel(HostCodexSkills())
        await host.bridge.expect(Self.bridge, reply: Self.snapshot(session: nil))
        await model.poll()

        model.draft = "/"
        await model.slash.load()

        let commands = model.slash.sections.flatMap(\.commands)
        #expect(commands.contains { $0.name == "review" && $0.prefix == "/" })
        #expect(!commands.contains { $0.name == "imagegen" }, "/ 選單不列 $ 的 skill")

        model.slash.update(draft: "$")
        #expect(model.slash.isVisible)
        #expect(model.slash.commands.map(\.name) == ["imagegen"])
        model.pick(slash: try #require(model.slash.commands.first))
        #expect(model.draft == "$imagegen ")
        #expect(model.inlineSlashNames.contains("$imagegen"))
    }

    @Test("主機回的 Agent 不是這個聊天的(例如給 Codex 聊天回 claude_code):不併任何 skill,只記類別診斷")
    func mismatchedAgentIsIgnored() async throws {
        let recorded = Mutex<[DiagnosticEvent]>([])
        let events = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { event in recorded.withLock { $0.append(event) } })
        let (host, model) = try codexModel(HostCodexSkills(agent: "claude_code"), events: events)
        await host.bridge.expect(Self.bridge, reply: Self.snapshot(session: nil))
        await model.poll()

        model.draft = "/"
        await model.slash.load()
        await events.flush()

        #expect(model.slash.sections.map(\.source) == [.builtIn])
        model.slash.update(draft: "$")
        #expect(!model.slash.isVisible)
        #expect(recorded.withLock { $0 } == [.interpretationUnknown(kind: "slash_list_agent", agent: "codex")])
    }

    @Test("請求失敗不是 Agent 不符:清單標示不完整(會重試),不記 slash_list_agent 診斷")
    func requestFailureIsIncompleteNotMismatch() async throws {
        let recorded = Mutex<[DiagnosticEvent]>([])
        let events = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { event in recorded.withLock { $0.append(event) } })
        let (host, model) = try codexModel(HostCodexSkills(fails: true), events: events)
        await host.bridge.expect(Self.bridge, reply: Self.snapshot(session: nil))
        await model.poll()

        model.draft = "/"
        await model.slash.load()
        await events.flush()

        #expect(model.slash.isIncomplete)
        #expect(model.slash.sections.map(\.source) == [.builtIn])
        #expect(recorded.withLock { $0 }.isEmpty)
    }

    @Test("$ 觸發載入的條件(同步斷言,不等背景 Task):已完整載入且沒有 $ 項目(Claude)才不觸發")
    func dollarTriggersLoadOnlyWithDollarItems() async throws {
        let dollar = SlashMenuModel.Trigger(range: 0..<1, query: "", placement: .leading, prefix: "$")
        let slash = SlashMenuModel.Trigger(range: 0..<1, query: "", placement: .leading, prefix: "/")

        let claude = SlashMenuModel(loader: { SlashMenuModelTests.catalog })
        #expect(claude.shouldRefresh(for: dollar), "還沒載入:不確定有沒有 $ 項目,要載入")
        await claude.load()
        #expect(claude.shouldRefresh(for: slash))
        #expect(!claude.shouldRefresh(for: dollar))

        let codex = SlashMenuModel(loader: { SlashMenuDollarTests.catalog })
        await codex.load()
        #expect(codex.shouldRefresh(for: dollar))

        let incomplete = SlashMenuModel(loader: { SlashCatalog(sections: SlashMenuModelTests.catalog.sections, isComplete: false) })
        await incomplete.load()
        #expect(incomplete.shouldRefresh(for: dollar), "清單不完整:可能漏了 $ 項目,要重讀")
    }
}
