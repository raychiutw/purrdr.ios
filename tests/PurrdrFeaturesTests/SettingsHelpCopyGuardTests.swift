import Foundation
@testable import PurrdrFeatures
import Testing

/// 設定畫面不再新增列尾說明與灰色說明字(#1153、spec #1152)。原始碼守門,先例 `ListActionColorUsageTests`。
///
/// 範圍是設定 tab、主機詳細頁與子頁、帳號、Plus。計數 `footer:` 與 `.font(.footnote／.caption)` 的灰色說明;
/// 例外在該行寫 `// help:exempt <原因>`(準則 (b) 法規就地揭露、(c) 主機上的步驟)。
/// 對現有頁面的基準(`baseline`)只能降不能升:票 2(#1154)逐頁清空,實際數量低於基準時也要同步調低,基準才不會過期。
@Suite("設定畫面說明文字守門")
struct SettingsHelpCopyGuardTests {
    static let pages = [
        "SettingsView.swift", "SettingsTab.swift", "GeneralSettingsPages.swift", "HostOverviewView.swift", "HostHomeSections.swift",
        "HostEditorView.swift", "HostSubpages.swift", "HostAgentPages.swift", "HostServiceSection.swift", "HostServiceInstallView.swift",
        "HostSyncSection.swift", "HostUsageSection.swift", "HostShareView.swift", "MemberView.swift", "AccountEntryViews.swift",
        "PlusView.swift", "PushDevicesSection.swift", "ClaudeHooksSection.swift", "AntigravityHooksSection.swift",
        "CodexPaneTitleSection.swift", "PermissionModeSection.swift", "RelayActivationSection.swift", "LiveActivitySettingsPage.swift",
        "DevicePublicKeyView.swift", "AgentIntegrationViews.swift", "CrossHostUsageView.swift", "HostServiceUpdateView.swift",
        "HostStatusSections.swift", "HostPushSection.swift", "AgentSetupPresentation.swift",
    ]

    /// 檔名 → 目前允許的(未豁免)說明數量。不在表內的頁面基準是 0。
    /// 2026-12-08 對 `integration/0.59.0` 的現況(票 2 #1154 逐頁清空;以 `footer:`、`.font(.footnote／.caption／.caption2)` 計數)。
    static let baseline: [String: Int] = [
        "AccountEntryViews.swift": 4, "AgentIntegrationViews.swift": 6, "AntigravityHooksSection.swift": 3, "CrossHostUsageView.swift": 2, "HostPushSection.swift": 4,
        "ClaudeHooksSection.swift": 4, "CodexPaneTitleSection.swift": 6, "DevicePublicKeyView.swift": 2,
        "GeneralSettingsPages.swift": 4, "HostAgentPages.swift": 2, "HostEditorView.swift": 7, "HostHomeSections.swift": 5,
        "HostOverviewView.swift": 6, "HostServiceInstallView.swift": 2, "HostServiceSection.swift": 5, "HostShareView.swift": 1,
        "HostSubpages.swift": 2, "HostSyncSection.swift": 1, "HostUsageSection.swift": 3, "MemberView.swift": 6,
        "PermissionModeSection.swift": 3, "PlusView.swift": 5, "PushDevicesSection.swift": 1, "RelayActivationSection.swift": 1,
        "SettingsTab.swift": 3, "SettingsView.swift": 1,
    ]

    static let patterns = ["footer:", ".font(.footnote)", ".font(.caption)", ".font(.caption2)"]

    static func violations(in file: SourceFile) -> [SourceMatch] {
        let hits = patterns.flatMap { file.matches($0) }
        return hits.filter { hit in !file.comments.contains { $0.line == hit.line && $0.text.contains("help:exempt") } }
            .sorted { $0.line < $1.line }
    }

    @Test("每個設定頁的說明數量不超過基準(新增要改成「!」說明頁,或在該行寫 // help:exempt 原因)")
    func noNewHelpCopy() throws {
        for name in Self.pages {
            let file = try SourceScan.file(name)
            let found = Self.violations(in: file)
            let allowed = Self.baseline[name, default: 0]
            #expect(found.count <= allowed,
                    "\(name) 有 \(found.count) 處列尾說明／灰色說明(基準 \(allowed)):設定畫面不放說明文字,必要的改用 HelpInfoButton,或在該行寫 // help:exempt <原因>\n\(SourceScan.report(found))")
        }
    }

    @Test("基準不過期:實際數量低於基準就要調低(票 2 逐步清空)")
    func baselineIsTight() throws {
        for (name, allowed) in Self.baseline {
            let found = try Self.violations(in: SourceScan.file(name)).count
            #expect(found == allowed, "\(name) 實際 \(found) 處,基準 \(allowed):請把基準改成 \(found)(降到 0 就刪掉那一列)")
        }
        #expect(Set(Self.baseline.keys).isSubset(of: Set(Self.pages)), "基準的檔案要在掃描頁面清單內")
    }

    @Test("掃描器:footer 與灰色說明字會被抓到,help:exempt 的不算")
    func scannerCatchesViolations() {
        let file = SourceFile(name: "Sample.swift", text: """
        Section { } footer: { Text("x") }
        Text("y").font(.footnote)
        Text("z").font(.caption) // help:exempt 法規
        """)
        #expect(Self.violations(in: file).map(\.line) == [1, 2])
    }

    @Test("留存清單文件存在,格式是 原文(en)｜原文(zh-Hant)｜原位置｜處置,處置是「刪除」或「進說明頁:<主題>」")
    func removedCopyDocumentFormat() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs/research/settings-removed-copy.md")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("| 原文(en) | 原文(zh-Hant) | 原位置 | 處置 |"))
        let topics = Set(HelpTopic.allCases.map(\.rawValue))
        for line in text.split(separator: "\n") where line.hasPrefix("| ") && !line.contains("原文(en)") && !line.hasPrefix("| ---") {
            let cells = line.split(separator: "|", omittingEmptySubsequences: false).dropFirst().dropLast().map { $0.trimmingCharacters(in: .whitespaces) }
            #expect(cells.count == 4, "欄數不對:\(line)")
            guard cells.count == 4 else { continue }
            let action = cells[3]
            if action == "刪除" { continue }
            let topic = action.replacingOccurrences(of: "進說明頁:", with: "")
            #expect(action.hasPrefix("進說明頁:") && topics.contains(topic), "處置要是「刪除」或「進說明頁:<HelpTopic>」:\(line)")
        }
    }
}
