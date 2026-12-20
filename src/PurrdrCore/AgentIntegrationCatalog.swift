import Foundation

/// 啟用 Agent 時主機會設定整合的 Agent(herdr 整合只有這三種)。
public enum AgentIntegrationCatalog {
    public static let installable: [AgentID] = [.claude, .codex, .agy]

    public static func isInstallable(_ agent: AgentID) -> Bool { installable.contains(agent) }

    /// 可直接拷貝到主機上執行的手動指令(安裝失敗時的退路)。
    public static func manualCommand(for agent: AgentID) -> String {
        "herdr integration install \(agent.canonicalName)"
    }
}
