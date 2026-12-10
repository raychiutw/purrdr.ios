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

    @Test("六個入口都列出至少一個會改的檔案,且有同意按鈕文字")
    func everyEntryListsFiles() {
        let all: [WriteHostConsent] = [
            .agentIntegration(.claude), .claudeHook, .antigravityApproval, .codexPaneTitle, .codexLauncher, .antigravityUsage,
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

    /// 實際掛載同意 sheet 的地方(每個同意內容都要在這些檔案裡被掛上;只在無人呼叫的擴充裡出現不算)。
    static let entries: [(file: String, factory: String)] = [
        ("AgentIntegrationViews.swift", "agentIntegration"),
        ("HostAgentPages.swift", "claudeHook"),
        ("HostAgentPages.swift", "antigravityApproval"),
        ("HostAgentPages.swift", "codexPaneTitle"),
        ("ConversationView.swift", "claudeHook"),  // 聊天的提問卡與核准卡
        ("HostAgentPages.swift", "codexLauncher"),  // Codex 啟動器收在 Agent 頁 Codex 的進階(#1265)
        ("HostAgentPages.swift", "antigravityUsage"),  // 用量讀取的開關只在 Agent 展開內(#1265)
    ]

    /// 掛載同意 sheet 的呼叫:`WriteHostConsentSheet(…)` 或 `writeHostConsent(…)`。
    static let mountNames = ["WriteHostConsentSheet", "writeHostConsent"]

    /// 違規:同意用 confirmationDialog 或 alert 做(「開啟／安裝」的同意),而不是統一 sheet。
    static func consentViolations(in file: SourceFile) -> [SourceMatch] {
        var found: [SourceMatch] = []
        for block in file.all.blocks(after: "confirmationDialog") where block.contains("acceptInstall") || block.contains("confirmInstall") {
            found.append(SourceMatch(file: file.name, line: block.tokens.first?.line ?? 0, range: 0 ..< 0))
        }
        found += file.matches(".alert(")
        return found
    }

    /// 同意內容 `factory` 是否出現在某個掛載呼叫的括號內(`consent: .x`、`writeHostConsent(.x`、`.agentIntegration(…)`)。
    static func mounts(_ factory: String, in file: SourceFile) -> Bool {
        let t = file.tokens
        for name in mountNames {
            for match in file.matches(name) {
                let open = match.range.upperBound
                guard open < t.count, t[open].text == "(", let close = SourceScanner.closer(of: open, in: t) else { continue }
                for i in open ..< close where t[i].kind == .identifier && t[i].text == factory && i > 0 && t[i - 1].text == "." { return true }
            }
        }
        return false
    }

    @Test("同意內容都實際掛在某個呼叫上(不是無人呼叫的擴充)")
    func entriesUseUnifiedSheet() throws {
        for (name, factory) in Self.entries {
            let file = try SourceScan.file(name)
            #expect(Self.mountNames.contains { file.contains($0) }, "\(name) 沒有用統一的同意 sheet")
            #expect(Self.mounts(factory, in: file), "\(name) 沒有在同意 sheet 的呼叫裡用 \(factory) 的同意內容")
            let violations = Self.consentViolations(in: file)
            #expect(violations.isEmpty, "\(name) 的同意不可用 confirmationDialog／alert:\n\(SourceScan.report(violations))")
        }
    }

    /// 違規:`writeHostConsent(…)` 括號內把動作包進 `Task`(不論呼叫什麼)(括號內的引數閉包,`blocks(after:)` 只認尾隨閉包,所以自己走 token)。
    static func taskWrappedAccepts(in file: SourceFile) -> [SourceMatch] {
        var found: [SourceMatch] = []
        for match in mountNames.flatMap({ file.matches($0) }) {
            let t = file.tokens
            let open = match.range.upperBound
            guard open < t.count, t[open].text == "(", let close = SourceScanner.closer(of: open, in: t) else { continue }
            // 括號內(agree、cancel)任何 `Task { … }` 都違規:不只 `accept…()`,`Task { await model.confirm() }` 一樣會落空。
            // 例外:Agent 整合的 `confirmConsent()`——它的 sheet binding 看 pendingConsent、開頭才清掉,Task 不會晚於收起。
            for i in open ..< close where t[i].kind == .identifier && t[i].text == "Task" {
                if t[i ..< close].contains(where: { $0.kind == .identifier && $0.text == "confirmConsent" }) { continue }
                found.append(SourceMatch(file: file.name, line: t[i].line, range: i ..< i + 1))
            }
        }
        return found
    }

    @Test("同意 sheet 的按鈕同步呼叫 accept…(),不包進 Task(#1002)")
    func sheetButtonsAreSynchronous() throws {
        var checked = 0
        for (name, _) in Self.entries {
            let file = try SourceScan.file(name)
            checked += Self.mountNames.reduce(0) { $0 + file.count($1) }
            let violations = Self.taskWrappedAccepts(in: file)
            #expect(violations.isEmpty, "\(name):agree 要同步呼叫 accept…():\n\(SourceScan.report(violations))")
        }
        #expect(checked >= 6, "掃不到同意 sheet 的呼叫(掃描規則壞了?)")
    }

    @Test("掃描:WriteHostConsentSheet 直接建構時,包進 Task 的 accept 也抓得到;掛載偵測要在括號內")
    func scannerCoversSheetConstruction() {
        let bad = SourceFile(name: "B.swift", text: "WriteHostConsentSheet(consent: .claudeHook, idPrefix: \"x\", agree: { Task { m.acceptInstall() } }, cancel: {})")
        #expect(!Self.taskWrappedAccepts(in: bad).isEmpty)
        #expect(Self.mounts("claudeHook", in: bad))
        let dead = SourceFile(name: "D.swift", text: "extension View { func f() -> some View { x } }  // .claudeHook 只在註解與無關處")
        #expect(!Self.mounts("claudeHook", in: dead))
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

    @Test("聊天的卡片不自己掛同意 sheet(卡片會隨輪詢重建);同意只掛在 ConversationView 整頁")
    func cardsDoNotMountConsent() throws {
        for name in ["NeedsYouCard.swift", "AgentRequestCardViews.swift", "ClaudeHooksSection.swift"] {
            let file = try SourceScan.file(name)
            for mount in Self.mountNames {
                #expect(!file.contains(mount), "\(name) 不可掛同意 sheet(\(mount)):掛在輪詢重建的卡片上,sheet 會被收掉")
            }
        }
        #expect(Self.mounts("claudeHook", in: try SourceScan.file("ConversationView.swift")))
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
