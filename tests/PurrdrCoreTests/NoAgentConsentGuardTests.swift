import Foundation
import Testing

/// 「啟用 Agent」就是同意(#1487、spec #1483、ADR-0002／ADR-0020 補遺)的原始碼守門:
/// 聊天、新增聊天、新增主機引導與設定頁都不再有逐項同意畫面、「之後再說」或子開關;`src/` 不能再有這些型別。
/// 規則表照 `NoAgentTextParsingGuardTests`:**新增禁用項只改下面的表**。
@Suite("Agent 設定沒有同意流程(原始碼守門)")
struct NoAgentConsentGuardTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    struct Rule: Sendable, CustomTestStringConvertible {
        let pattern: String
        let reason: String
        var testDescription: String { pattern }
    }

    /// 已刪除的檔案(在 `src/` 底下不得再出現)。
    static let forbiddenFiles: [(path: String, reason: String)] = [
        ("src/PurrdrAgentFeatures/AgentIntegrationConsent.swift", "Agent 整合的同意存放與「之後再說」已刪(#1487)"),
        ("src/PurrdrAgentFeatures/ClaudeHooksSettingsModel.swift", "Claude Code hook 是啟用的一項,不再有獨立開關與同意(#1487)"),
        ("src/PurrdrFeatures/ClaudeHookOffer.swift", "聊天裡不再有 hook 的獨立入口(#1487)"),
        ("src/PurrdrHTTPS/HostServiceAgentIntegration.swift", "舊的 agent_integration.* 訊息 app 不再送,改走 agent_activation(#1487)"),
        ("src/PurrdrFeatures/WriteHostConsent.swift", "統一的「寫入主機設定」同意 sheet 已刪(#1487)"),
    ]

    static let rules: [Rule] = [
        Rule(pattern: #"\bAgentIntegrationConsent(Sheet|Storing)?\b"#, reason: "Agent 整合不再逐台主機同意"),
        Rule(pattern: #"\b(InMemory|UserDefaults)AgentIntegrationConsent\b"#, reason: "同意存放已刪"),
        Rule(pattern: #"\bagentIntegrationConsent\b"#, reason: "同意存放已刪(含 modifier 與依賴欄位)"),
        Rule(pattern: #"\bWriteHostConsent(Sheet)?\b|\bwriteHostConsent\("#, reason: "統一的同意 sheet 已刪,啟用 Agent 就是同意"),
        Rule(pattern: #"\bClaudeHooksSettingsModel\b"#, reason: "hook 是啟用的一項,狀態讀 agent_activation"),
        Rule(pattern: #"\b(ClaudeHookOffer|claudeHookOffer)\b"#, reason: "聊天的 hook 入口併入同一張狀態卡"),
        Rule(pattern: #"\b(AgentIntegrationProviding|HostServiceAgentIntegration|AgentIntegrationInstallOutcome)\b"#, reason: "舊的整合安裝介面已刪,聊天只送 agent_activation.enable"),
        Rule(pattern: #"demoAgentIntegration"#, reason: "「Agent 還沒啟用」的 Demo 情境已刪,規則由 model 測試守"),
        Rule(pattern: #"\bshouldAskProactively\b"#, reason: "Agent 設定不再主動詢問"),
        Rule(pattern: #"\b(AntigravityHooksSettingsModel|AntigravityHooksSection|CodexPaneTitleSettingsModel|CodexPaneTitleSection|CodexLauncherSection)\b"#, reason: "子開關已刪,隨 Agent 開關一起啟用"),
    ]

    private static func sources() throws -> [SourceTree.Source] {
        try SourceTree.swiftSources(under: root.appending(path: "src")).filter { relativePath(of: $0) != "src/PurrdrCore/HostServiceProtocol.swift" }
    }

    private static func relativePath(of source: SourceTree.Source) -> String {
        let prefix = root.standardizedFileURL.path + "/"
        let path = source.url.standardizedFileURL.path
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    @Test("已刪除的同意相關檔案不在 src", arguments: forbiddenFiles.map(\.path))
    func deletedFilesStayDeleted(path: String) {
        #expect(!FileManager.default.fileExists(atPath: Self.root.appending(path: path).path), "\(path) 還在")
    }

    @Test("src 沒有同意 sheet 與子開關的型別", arguments: rules)
    func noConsentType(rule: Rule) throws {
        let compiled = CompiledPatterns([rule.pattern])
        let offenders = try Self.sources().filter { !compiled.matches(in: $0.text).isEmpty }.map { Self.relativePath(of: $0) }
        #expect(offenders.isEmpty, "\(rule.pattern) 又出現在 \(offenders):\(rule.reason)")
    }
}
