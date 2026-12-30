import Foundation
import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import PurrdrSSH
import Testing

/// Demo 主機的 Antigravity 情境(`antigravity`,#446):多一個 Antigravity Agent「garden」,對話紀錄是 agy 的真實格式,
/// 畫面狀態列是「accept-edits · Gemini 4 Neon · medium」。預設的 Demo 沒有它(不改變其他 UI 測試的列數)。
@Suite("Demo 主機的 Antigravity")
struct DemoAntigravityTests {
    static let conversationID = "d3m0a9a9-0000-4000-8000-000000000004"
    static let target = TranscriptTarget(
        dialect: .antigravity, location: TranscriptLocation(locator: .antigravity, reference: .id(conversationID)), key: .session(conversationID))

    @Test("預設的 Demo 沒有 Antigravity;情境多一個 agy Agent,帶 session id")
    func scenarioAddsAnAntigravityAgent() async throws {
        let standard = try await HerdrClient(channel: DemoHost()).snapshot()
        #expect(!standard.agents.contains { $0.kind == "agy" })

        let snapshot = try await HerdrClient(channel: DemoHost(scenario: .antigravity)).snapshot()
        let agy = try #require(snapshot.agents.first { $0.kind == "agy" })
        #expect(agy.paneID == "w4:p1" && agy.workspaceLabel == "garden" && agy.status == .done)
        #expect(agy.session == AgentSessionReference(kind: "id", value: Self.conversationID))
        #expect(snapshot.agents.count == standard.agents.count + 1)
        #expect(AgentCatalog.profile(forHerdrName: agy.kind).id == .agy)
    }

    private static func openedPage(_ host: DemoHost) async throws -> HostServiceProtocol.ConversationPage {
        let connection = DemoConversationReader(host: host).connection
        let file = try await connection.locateTranscript(#require(Self.target.location))
        #expect(file.path == "/Users/demo/.gemini/antigravity-cli/brain/\(Self.conversationID)/.system_generated/logs/transcript.jsonl")
        let stream = try await connection.openConversation(path: file.path, limit: 300, maxBytes: nil, cursor: nil)
        await connection.closeConversation(streamID: stream.streamID)
        return stream.page
    }

    @Test("對話紀錄用 agy 的位置規則定位,經聊天通道讀到已解析的對話,帶模型與 token")
    func transcriptIsReadThroughTheConversationChannel() async throws {
        let page = try await Self.openedPage(DemoHost(scenario: .antigravity))

        let items = Conversation.items(from: ConversationPageDecoding.messages(in: page))
        #expect(items.count >= 3)
        #expect(page.metadata?.model == "Gemini 4 Neon" && page.metadata?.effort == "medium")
        #expect(page.progress?.context?.tokens == 3600 + 5100)
    }

    @Test("送出 prompt:對話紀錄接上使用者那一行與示範回覆;! 指令也一樣只回示範說明")
    func promptIsAppended() async throws {
        let host = DemoHost(scenario: .antigravity)
        let client = HerdrClient(channel: host)
        _ = try await client.prompt(target: "w4:p1", text: "!ls", wait: nil)
        let page = try await Self.openedPage(host)

        let items = Conversation.items(from: ConversationPageDecoding.messages(in: page))
        guard case .user(let user) = items.dropLast().last else {
            Issue.record("倒數第二項不是使用者訊息:\(items)")
            return
        }
        #expect(user.text == "!ls")
        guard case .agentText(let reply) = items.last else {
            Issue.record("最後一項不是回覆")
            return
        }
        #expect(reply.markdown.contains("demo host"))
    }
}

/// Demo 主機直接產生結構化的 Agent 控制狀態(`agent.controls`,#1406、ADR-0037),不經任何畫面文字。
@Suite("Demo 主機的 Agent 控制狀態")
struct DemoAgentControlsTests {
    private static func connection(_ host: DemoHost) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })
    }

    @Test("Claude:模型、effort、權限模式與三種可切換的模式;主機切換(agent.controls.switch)後三項都跟著變,不經按鍵")
    func claudeControlsFollowSwitch() async throws {
        let host = DemoHost()
        let connection = Self.connection(host)

        let first = try await connection.agentControls(paneID: "w1:p1", source: .herdrPane)
        #expect(first.model.knownValue == "claude-opus-5-5")
        #expect(first.effort.knownValue == "medium")
        #expect(first.permissionMode.knownValue == "normal")
        #expect(first.permissionModeOptions == ["normal", "acceptEdits", "plan"])

        let expecting = SendExpectation()
        let mode = try await connection.switchAgentControl(paneID: "w1:p1", control: .permissionMode, value: "plan", expecting: expecting, source: .herdrPane)
        #expect(mode.outcome == .switched && mode.controls.permissionMode.knownValue == "plan")
        let effort = try await connection.switchAgentControl(paneID: "w1:p1", control: .effort, value: "high", expecting: expecting, source: .herdrPane)
        #expect(effort.outcome == .switched && effort.controls.effort.knownValue == "high")
        let model = try await connection.switchAgentControl(paneID: "w1:p1", control: .model, value: "claude-sonnet-5-5", expecting: expecting, source: .herdrPane)
        #expect(model.outcome == .switched)

        let after = try await connection.agentControls(paneID: "w1:p1", source: .herdrPane)
        #expect(after.permissionMode.knownValue == "plan" && after.effort.knownValue == "high" && after.model.knownValue == "claude-sonnet-5-5")
        // 沒有按鍵、沒有畫面:Demo 不收任何 pane.send_keys。
    }

    @Test("Demo 的切換回報主機的結果:不在可選項是 unsupported、Codex 沒有這項控制、等你回覆是 busy")
    func demoSwitchOutcomes() async throws {
        let connection = Self.connection(DemoHost())
        let expecting = SendExpectation()
        let notOffered = try await connection.switchAgentControl(paneID: "w1:p1", control: .effort, value: "ultra", expecting: expecting, source: .herdrPane)
        #expect(notOffered.outcome == .unsupported && notOffered.reason == .valueNotOffered)
        let codex = try await connection.switchAgentControl(paneID: "w3:p1", control: .permissionMode, value: "plan", expecting: expecting, source: .herdrPane)
        #expect(codex.outcome == .unsupported && codex.reason == .agentUnsupported)
        let blocked = try await connection.switchAgentControl(paneID: "w2:p1", control: .permissionMode, value: "plan", expecting: expecting, source: .herdrPane)
        #expect(blocked.outcome == .busy && blocked.reason == .waitingForAnswer)
    }

    @Test("Codex:沒有權限模式(unsupported),沒有對話紀錄時模型與 effort 是 unknown")
    func codexHasNoPermissionMode() async throws {
        let controls = try await Self.connection(DemoHost()).agentControls(paneID: "w3:p1", source: .herdrPane)

        #expect(controls.permissionMode.state == .unsupported)
        #expect(controls.model.state == .unknown)
        #expect(controls.unknownControls == ["model", "effort"])
    }

    @Test("Antigravity 情境:狀態列給的模式、模型與 effort,輪替四種")
    func antigravityScenario() async throws {
        let controls = try await Self.connection(DemoHost(scenario: .antigravity)).agentControls(paneID: "w4:p1", source: .herdrPane)

        #expect(controls.model.display == "Gemini 4 Neon")
        #expect(controls.permissionMode.knownValue == "acceptEdits")
        #expect(controls.permissionModeOptions == ["normal", "acceptEdits", "plan", "auto"])
    }
}
