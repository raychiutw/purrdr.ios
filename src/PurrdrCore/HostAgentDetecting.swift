import Foundation

/// 偵測主機上裝了哪些 Agent(#477、#783):唯讀,主機服務看家目錄裡各 Agent 的設定資料夾在不在(`agents.installed`)。
/// 連不上主機時丟出錯誤,不當作一個都沒裝(一個都沒裝是回傳空集合),呼叫端下次再偵測。
public protocol HostAgentDetecting: Sendable {
    func installedAgents() async throws -> Set<AgentID>
}
