import Foundation
import PurrdrCore
import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 主機的畫面判讀(#1409、ADR-0037):經主機服務協定的 `pane.screen_state` 直接給結構化的即時預覽與建議提示詞,不經畫面文字。
/// ledger(完成的 Claude Code)有建議,送出 prompt 後換下一句、最後消失;Codex 工作中有預覽、建議是 unsupported。
@Suite("Demo 主機:畫面判讀")
struct DemoScreenStateTests {
    static func state(on host: DemoHost, paneID: String = "w1:p1") async throws -> ReportedScreenState {
        let connection = HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })
        return try await connection.paneScreenState(paneID: paneID, want: [.livePreview, .suggestion])
    }

    @Test("ledger 有建議、沒有預覽;送出 prompt 後換下一句,再送就沒有;開面板的 slash 指令不算")
    func suggestionAdvancesWithPrompts() async throws {
        let host = DemoHost()
        let client = HerdrClient(channel: host)
        let first = "Add a test for CSV export with commas in the memo"

        #expect(try await Self.state(on: host).suggestion == .text(first))
        #expect(try await Self.state(on: host).livePreview == ReportedScreenReading.absent)

        _ = try await client.prompt(target: "w1:p1", text: "/model", wait: nil)
        try await client.sendKeys(paneID: "w1:p1", keys: ["esc"])
        #expect(try await Self.state(on: host).suggestion == .text(first))

        _ = try await client.prompt(target: "w1:p1", text: first, wait: nil)
        #expect(try await Self.state(on: host).suggestion == .text("Run the tests"))

        _ = try await client.prompt(target: "w1:p1", text: "hello", wait: nil)
        #expect(try await Self.state(on: host).suggestion == ReportedScreenReading.absent)
    }

    @Test("Codex 工作中有預覽、建議不支援;需要你的 weather-app 兩項都沒有")
    func otherAgents() async throws {
        let host = DemoHost()
        let codex = try await Self.state(on: host, paneID: "w3:p1")
        #expect(codex.livePreview?.text != nil)
        #expect(codex.suggestion == .unsupported)

        let blocked = try await Self.state(on: host, paneID: "w2:p1")
        #expect(blocked.livePreview == ReportedScreenReading.absent)
    }

    @Test("沒列在 want 的項目不在結果裡")
    func wantFiltersItems() async throws {
        let connection = HTTPSHostConnection(transport: DemoHostServiceTransport(host: DemoHost()), deviceToken: { "demo-device-token" })
        let state = try await connection.paneScreenState(paneID: "w1:p1", want: [.suggestion])
        #expect(state.livePreview == nil)
        #expect(state.suggestion != nil)
    }
}
