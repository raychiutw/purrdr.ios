import PurrdrCore

/// 「只停一個背景子代理」的接縫(purrdr.ios#1722)。主機協定還沒有停止識別碼與停一個的訊息(purrdr.host#549),
/// 所以只有 Demo 傳輸實作:正式連線的清單沒有識別碼,也送不出停一個。協定有了之後改成 `HTTPSHostConnection` 直接對應,移除這個接縫。
/// 暫時的接點:只有 Demo 傳輸實作。purrdr.host#549 的協定同步進來後移除,改由 HTTPS 對應協定訊息。
package protocol SubagentStopping: Sendable {
    /// 給能單獨停止的列補上識別碼。
    func addingStopIDs(to pane: ReportedAgentsPane, paneID: String) async -> ReportedAgentsPane
    func stopSubagent(paneID: String, stopID: String, expectedSession: String?) async throws -> AgentStopReport
}
