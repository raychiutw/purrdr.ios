import Testing

@testable import PurrdrCore

@Suite("啟用 Agent:失敗原因碼分類")
struct AgentActivationRenamedCodesTests {
    @Test(
        "主機改名後的兩個原因碼(purrdr.host#399)算可再試的失敗,不是認不得",
        arguments: ["agent_integration_internal_error", "agent_integration_journal_failed"])
    func renamedFailedCodes(code: String) {
        #expect(AgentActivationReason(code: code, state: .failed) == .failed)
    }
}
