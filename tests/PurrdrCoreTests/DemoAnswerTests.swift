import Foundation
import PurrdrCore
import PurrdrDemo
import Testing

/// Demo 主機的「需要你」情境(行為規格 F21):畫面、按鍵與狀態變化都走正式的 client 指令。
@Suite("Demo 主機：回答需要你")
struct DemoAnswerTests {
    static func status(_ paneID: String, on host: DemoHost) async throws -> AgentStatus? {
        try await HerdrClient(channel: host).snapshot().agents.first { $0.paneID == paneID }?.status
    }

    static func prompt(_ paneID: String, on host: DemoHost) async throws -> BlockedPrompt? {
        BlockedPromptParser.parse(screen: try await HerdrClient(channel: host).readPane(paneID: paneID), agentKind: "claude")
    }

    @Test("weather-app 卡在 Bash 權限：畫面上有問題與三個選項;回答 1 後不再需要你")
    func bashPermissionResolvesAfterAnswer() async throws {
        let host = DemoHost()
        let prompt = try #require(try await Self.prompt("w2:p1", on: host))
        #expect(prompt.kind == .menu)
        #expect(prompt.details?.title == "Bash command")
        #expect(prompt.options.count == 3)

        try await HerdrClient(channel: host).sendKeys(paneID: "w2:p1", keys: ["1"])

        #expect(try await Self.status("w2:p1", on: host) == .done)
        #expect(try await Self.prompt("w2:p1", on: host) == nil)
    }

    @Test("Bash 權限：數字加 Enter(錯的按鍵規則)不算回答")
    func digitWithEnterDoesNotAnswerClaude() async throws {
        let host = DemoHost()

        try await HerdrClient(channel: host).sendKeys(paneID: "w2:p1", keys: ["1", "enter"])

        #expect(try await Self.status("w2:p1", on: host) == .blocked)
    }

    @Test("觸發語「ask me」不再開逐鍵作答的提問畫面(提問走 agent_requests,#807):狀態維持完成,畫面是閒置")
    func askMeNoLongerOpensKeyboardQuestion() async throws {
        let host = DemoHost()
        let client = HerdrClient(channel: host)
        _ = try await client.prompt(target: "w1:p1", text: "ask me", wait: .seconds(8))

        #expect(try await Self.status("w1:p1", on: host) == .done)
        #expect(try await Self.prompt("w1:p1", on: host) == nil)
    }

    @Test("觸發語「trust」:ledger 顯示資料夾信任(狀態仍是閒置、prompt 被 agent_input_pending 拒絕);down+enter 信任後恢復")
    func trustScenario() async throws {
        let host = DemoHost()
        let client = HerdrClient(channel: host)
        _ = try await client.prompt(target: "w1:p1", text: "trust", wait: .seconds(8))

        #expect(try await Self.status("w1:p1", on: host) == .done)
        #expect(try await Self.prompt("w1:p1", on: host)?.kind == .trust)
        await #expect(throws: HerdrError.herdr(code: "agent_input_pending", message: "agent is waiting for input; answer it first")) {
            _ = try await client.prompt(target: "w1:p1", text: "hello", wait: .seconds(8))
        }

        try await client.sendKeys(paneID: "w1:p1", keys: ["down", "enter"])

        #expect(try await Self.prompt("w1:p1", on: host) == nil)
    }
}
