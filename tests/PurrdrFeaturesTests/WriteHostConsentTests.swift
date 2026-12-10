#if os(macOS)
import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 統一的「寫入主機設定」同意 sheet(#1262、ADR-0020 2026-12-10 補遺)。
/// 五個入口(Agent 整合、Claude Code hook、Antigravity 手機核准、Codex 標題設定、Codex 啟動器)同意畫面形式一致:
/// 都用 `WriteHostConsentSheet`(列出會改的檔案),不再各自用 confirmationDialog 或 alert。
@Suite("寫入主機設定同意")
struct WriteHostConsentTests {
    // MARK: 內容(model 層純值)

    @Test("五個入口都列出至少一個會改的檔案,且有同意按鈕文字")
    func everyEntryListsFiles() {
        let all: [WriteHostConsent] = [
            .agentIntegration(.claude), .claudeHook, .antigravityApproval, .codexPaneTitle, .codexLauncher,
        ]
        for consent in all {
            #expect(!consent.files.isEmpty, "\(consent.title) 沒列出會改的檔案")
            #expect(!consent.confirmTitle.isEmpty)
            #expect(!consent.summary.isEmpty)
        }
    }

    @Test("Agent 整合列出的檔案就是 AgentIntegrationCatalog.touchedFiles")
    func agentIntegrationFilesMatchCatalog() {
        for agent in AgentIntegrationCatalog.installable {
            let consent = WriteHostConsent.agentIntegration(agent)
            #expect(consent.files.map(\.name) == AgentIntegrationCatalog.touchedFiles(for: agent).map(\.path))
        }
    }

    @Test("Antigravity 手機核准的同意講清楚後果:等你回答時主機上看不到提問")
    func antigravityStatesConsequence() {
        #expect(WriteHostConsent.antigravityApproval.caution != nil)
        #expect(WriteHostConsent.claudeHook.caution == nil)
    }

    @Test("Codex 啟動器的同意由統一內容提供,model 有同步的 accept 入口(#1002)")
    @MainActor
    func launcherAcceptIsSynchronous() async {
        let host = FakeCodexLauncher(isInstalled: false, isSupported: true)
        let model = CodexLauncherModel(host: host)
        await model.load()
        await model.request()
        #expect(model.isConfirmingInstall)
        model.cancelConsent()
        #expect(!model.isConfirmingInstall)
        await model.request()
        let task = model.acceptInstall()
        #expect(model.state == .installing)
        await task?.value
        #expect(model.state == .on)
    }

    // MARK: 原始碼守門

    /// 五個入口檔案各自必須呼叫統一元件。
    static let entries: [(file: String, factory: String)] = [
        ("AgentIntegrationViews.swift", "agentIntegration"),
        ("ClaudeHooksSection.swift", "claudeHook"),
        ("AntigravityHooksSection.swift", "antigravityApproval"),
        ("CodexPaneTitleSection.swift", "codexPaneTitle"),
        ("CodexLauncherSection.swift", "codexLauncher"),
    ]

    /// 違規:同意用 confirmationDialog 或 alert 做(「開啟／安裝」的同意),而不是統一 sheet。
    static func consentViolations(in file: SourceFile) -> [SourceMatch] {
        var found: [SourceMatch] = []
        for block in file.all.blocks(after: "confirmationDialog") where block.contains("acceptInstall") || block.contains("confirmInstall") {
            found.append(SourceMatch(file: file.name, line: block.tokens.first?.line ?? 0, range: 0 ..< 0))
        }
        found += file.matches(".alert(")
        return found
    }

    @Test("五個入口的同意都用統一的 writeHostConsent sheet")
    func entriesUseUnifiedSheet() throws {
        for (name, factory) in Self.entries {
            let file = try SourceScan.file(name)
            #expect(file.contains("writeHostConsent") || file.contains("WriteHostConsentSheet"), "\(name) 沒有用統一的同意 sheet")
            #expect(file.contains("WriteHostConsent.\(factory)") || file.contains(".\(factory)"), "\(name) 沒有用 \(factory) 的同意內容")
            let violations = Self.consentViolations(in: file)
            #expect(violations.isEmpty, "\(name) 的同意不可用 confirmationDialog／alert:\n\(SourceScan.report(violations))")
        }
    }

    /// 違規:`writeHostConsent(…)` 括號內把 `accept…()` 包進 `Task`(括號內的引數閉包,`blocks(after:)` 只認尾隨閉包,所以自己走 token)。
    static func taskWrappedAccepts(in file: SourceFile) -> [SourceMatch] {
        var found: [SourceMatch] = []
        for match in file.matches("writeHostConsent") {
            let t = file.tokens
            let open = match.range.upperBound
            guard open < t.count, t[open].text == "(", let close = SourceScanner.closer(of: open, in: t) else { continue }
            for i in open ..< close where t[i].kind == .identifier && t[i].text == "Task" {
                for j in i ..< close
                where t[j].kind == .identifier && t[j].text.hasPrefix("accept") && j > 0 && t[j - 1].text == "." {
                    found.append(SourceMatch(file: file.name, line: t[j].line, range: j ..< j + 1))
                }
            }
        }
        return found
    }

    @Test("同意 sheet 的按鈕同步呼叫 accept…(),不包進 Task(#1002)")
    func sheetButtonsAreSynchronous() throws {
        var checked = 0
        for (name, _) in Self.entries {
            let file = try SourceScan.file(name)
            checked += file.count("writeHostConsent")
            let violations = Self.taskWrappedAccepts(in: file)
            #expect(violations.isEmpty, "\(name):agree 要同步呼叫 accept…():\n\(SourceScan.report(violations))")
        }
        #expect(checked >= 4, "掃不到 writeHostConsent 呼叫(掃描規則壞了?)")
    }

    @Test("掃描:包進 Task 的 accept 會被抓到,同步的不會")
    func scannerCatchesTaskWrappedAccept() {
        let bad = SourceFile(name: "B.swift", text: "x.writeHostConsent(.a, isPresented: p, idPrefix: \"x\", agree: { Task { model.acceptInstall() } }, cancel: {})")
        #expect(!Self.taskWrappedAccepts(in: bad).isEmpty)
        let good = SourceFile(name: "G.swift", text: "x.writeHostConsent(.a, isPresented: p, idPrefix: \"x\", agree: { model.acceptInstall() }, cancel: {})")
        #expect(Self.taskWrappedAccepts(in: good).isEmpty)
    }

    @Test("掃描:confirmationDialog／alert 做的同意會被抓到,統一 sheet 不會")
    func scannerCatchesOldStyle() {
        let dialog = SourceFile(name: "D.swift", text: """
        Toggle("x", isOn: b).confirmationDialog("Turn On?", isPresented: $p) {
            Button("Turn On") { model.acceptInstall() }
        }
        """)
        #expect(!Self.consentViolations(in: dialog).isEmpty)
        let alert = SourceFile(name: "A.swift", text: "Group {}.alert(\"Install?\", isPresented: $p) { Button(\"Install\") {} }")
        #expect(!Self.consentViolations(in: alert).isEmpty)
        let sheet = SourceFile(name: "S.swift", text: """
        Toggle("x", isOn: b).writeHostConsent(.claudeHook, isPresented: p, idPrefix: "x", agree: { model.acceptInstall() }, cancel: {})
        """)
        #expect(Self.consentViolations(in: sheet).isEmpty)
    }

    @Test("關閉(破壞性)仍是 confirmationDialog,不改成 sheet")
    func turnOffStaysDialog() throws {
        for name in ["ClaudeHooksSection.swift", "AntigravityHooksSection.swift"] {
            let file = try SourceScan.file(name)
            #expect(file.contains("confirmationDialog"), "\(name) 的關閉確認要是 confirmationDialog")
            #expect(file.contains("acceptTurnOff"))
        }
    }
}
#endif
