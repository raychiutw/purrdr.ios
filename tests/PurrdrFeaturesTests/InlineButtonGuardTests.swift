import Foundation
import Testing

/// 頁內按鈕收尾守門(#859、spec #848、ADR-0025)。原始碼守門,prior art:`ListActionColorUsageTests`、`ProminentFillUsageTests`、`GlassLevelUsageTests`。
/// 內容區只能用共用按鈕修飾;控制層(輸入列、停止列、sheet 確認鈕等)列在 `exceptions`,每一項附原因。
@Suite("頁內按鈕守門")
struct InlineButtonGuardTests {
    // MARK: - 內容區不自己寫按鈕樣式

    /// 內容區不得出現的寫法。`.controlSize(` 另外處理:`ProgressView` 的尺寸不是按鈕。
    static let forbiddenMarkers = [
        "buttonStyle(.bordered)", "buttonStyle(.borderedProminent)", "buttonStyle(.glass)", "buttonStyle(.glassProminent)",
        ".buttonBorderShape(", "filledProminentButtonStyle()", "filledGlassProminentButtonStyle()", "glassOrNeutralDisabledButtonStyle()",
    ]
    static let controlSizeMarker = ".controlSize("
    static let allMarkers = forbiddenMarkers + [controlSizeMarker]

    struct Exception {
        let markers: [String]
        let reason: String
    }

    /// 例外:檔名 → 這個檔案可以寫的標記與原因。清單裡的標記必須真的還在檔案裡(`exceptionsAreStillNeeded`),用不到就刪。
    static let exceptions: [String: Exception] = [
        "FilledProminentButtonStyle.swift": Exception(
            markers: allMarkers, reason: "共用填色修飾的定義檔(控制層的送出鍵、toolbar 確認鈕、斜線面板用它)"),
        "InlineButtonStyle.swift": Exception(
            markers: [".controlSize(", "buttonStyle(.bordered)"], reason: "共用頁內按鈕修飾的定義檔(系統按鈕尺寸與底部動作列的次要 bordered 鈕;實心膠囊在 FilledProminentButtonStyle.swift 的 solidCapsuleButton)"),
        "ComposerView.swift": Exception(
            markers: ["buttonStyle(.bordered)", ".buttonBorderShape("],
            reason: "輸入列是控制層:送出鍵、圓形附加鈕、次要鈕,不是頁內按鈕"),
        "ModelCapsule.swift": Exception(
            markers: [".buttonBorderShape("], reason: "輸入列上的模型膠囊,控制層"),
        "SlashPanelCard.swift": Exception(
            markers: ["buttonStyle(.glass)", ".buttonBorderShape("],
            reason: "取代輸入框的斜線面板,頂列的取消與確定是控制層"),
        "StopBar.swift": Exception(
            markers: ["buttonStyle(.bordered)", ".buttonBorderShape("], reason: "停止列在輸入列上方,控制層(#627)"),
        "JumpToLatestButton.swift": Exception(
            markers: ["buttonStyle(.glass)", ".buttonBorderShape(", ".controlSize("], reason: "跳到最新鈕(聊天與終端機共用,#922),浮在內容上的控制層(#627)"),
        "BrandSolid.swift": Exception(
            markers: ["buttonStyle(.borderedProminent)"], reason: "控制層實心按鈕(右上 ✓／＋、送出、停止)共用樣式的定義檔(#1376)"),
        "TopBarViews.swift": Exception(
            markers: [".buttonBorderShape("], reason: "頂列右上「＋」是工具列圓形實心鈕,導覽層(#1376)"),
        "QuestionCardViews.swift": Exception(
            markers: ["buttonStyle(.bordered)", "filledProminentButtonStyle()"],
            reason: "提問 dock 取代輸入列,並排按鈕與標準最小寬 200pt 衝突,#850 已確認要另議"),
        "ComposerImageViews.swift": Exception(
            markers: [".buttonBorderShape("], reason: "系統 PasteButton 只能用 buttonBorderShape 調形狀"),
    ]

    /// 檔案裡違規的位置(`檔名:行號 標記`);例外清單內的標記不算。
    static func styleViolations(in file: SourceFile, exceptions: [String: Exception] = InlineButtonGuardTests.exceptions) -> [String] {
        let allowed = Set(exceptions[file.name]?.markers ?? [])
        var violations: [String] = []
        for marker in forbiddenMarkers where !allowed.contains(marker) {
            violations += file.matches(marker).map { "\($0.location) \(marker)" }
        }
        if !allowed.contains(controlSizeMarker) {
            for match in file.matches(controlSizeMarker) where file.all.chainRoot(of: match) != "ProgressView" {
                violations.append("\(match.location) \(controlSizeMarker)")
            }
        }
        return violations
    }

    @Test("內容區不直接寫 bordered／glass／buttonBorderShape／controlSize,只用共用按鈕修飾")
    func contentAreaUsesOnlySharedInlineButtons() {
        let files = SourceScan.files(.features)
        #expect(files.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        let violations = files.flatMap { Self.styleViolations(in: $0) }
        #expect(violations.isEmpty, "改用 primaryInlineButton()／secondaryInlineButton() 等共用修飾,或把控制層列進 exceptions 並寫原因:\n\(violations.joined(separator: "\n"))")
    }

    @Test("例外清單不過期:檔案存在、標記還在、原因不是空的")
    func exceptionsAreStillNeeded() throws {
        for (name, exception) in Self.exceptions {
            let file = try SourceScan.file(name)
            #expect(!exception.reason.isEmpty, "\(name) 的例外要寫原因")
            for marker in exception.markers where name != "FilledProminentButtonStyle.swift" {
                #expect(file.contains(marker), "\(name) 已經沒有 \(marker),從例外清單移除")
            }
        }
    }

    @Test("掃描器:違規寫法會被抓到,ProgressView 的 controlSize 與例外清單內的不算")
    func styleScannerCatchesViolations() {
        let bad = SourceFile(name: "Synthetic.swift", text: """
        Button("Go") { go() }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        Button("Next") { next() }
            .filledProminentButtonStyle()
        """)
        #expect(Self.styleViolations(in: bad).count == 4)

        let progress = SourceFile(name: "Synthetic.swift", text: """
        ProgressView()
            .controlSize(.small)
            .accessibilityHidden(true)
        """)
        #expect(Self.styleViolations(in: progress).isEmpty)

        let listed = [bad.name: Exception(markers: Self.allMarkers, reason: "測試")]
        #expect(Self.styleViolations(in: bad, exceptions: listed).isEmpty)
        let partial = [bad.name: Exception(markers: [".controlSize("], reason: "測試")]
        #expect(Self.styleViolations(in: bad, exceptions: partial).count == 3)
    }

    // MARK: - 一頁最多一顆主要按鈕

    /// 同一個檔案超過一顆主要按鈕時,它們必須是互斥的狀態(switch／if 的不同分支);檔名 → 上限與原因。
    static let primaryButtonAllowance: [String: (limit: Int, reason: String)] = [
        "AgentIntegrationViews.swift": (3, "失敗重試、讀不到狀態的重試與設定是 switch 的不同分支"),
        "AgentListView.swift": (3, "沒有主機、離線、載入失敗是 switch 的不同分支"),
        "ChangesView.swift": (2, "載入失敗的重試與送出審查意見是不同狀態"),
        "FolderBrowserView.swift": (2, "資料夾載入失敗的重試與不在允許範圍的「顯示允許的資料夾」是 switch 的不同分支"),
        "TextEditorView.swift": (2, "載入失敗的重試與只能下載的「下載」是 switch 的不同分支"),
        "HostOverviewView.swift": (3, "主機狀態 switch 的不同分支,一次只會出現一顆"),
        "NewChatView.swift": (2, "開始新聊天與資料夾載入失敗的重試是不同狀態"),
        "RelayPairingView.swift": (5, "掃描、確認是同一台、完成、再掃一次、改用 HTTPS 或 SSH 分屬不同階段(switch 的不同分支),同階段只有一顆"),
        "PaneTerminalView.swift": (2, "Take Over 與 Reconnect 是 if／else 的互斥分支"),
    ]

    static func primaryButtonCount(in file: SourceFile) -> Int {
        file.count("primaryInlineButton(") + file.count("inlineButton(.primary")
    }

    @Test("同一個 View 檔最多一顆主要按鈕(互斥狀態的例外列在清單,附原因)")
    func atMostOnePrimaryButtonPerFile() {
        let files = SourceScan.files(.features).filter { $0.name != "InlineButtonStyle.swift" }
        var violations: [String] = []
        for file in files {
            let count = Self.primaryButtonCount(in: file)
            let limit = Self.primaryButtonAllowance[file.name]?.limit ?? 1
            if count > limit { violations.append("\(file.name):\(count) 顆(上限 \(limit))") }
        }
        #expect(violations.isEmpty, "一頁最多一顆主要按鈕;其餘改 secondaryInlineButton(),互斥狀態才列進 primaryButtonAllowance:\n\(violations.joined(separator: "\n"))")
    }

    @Test("主要按鈕的例外清單不過期:實際數量要等於上限")
    func primaryAllowanceMatchesReality() throws {
        for (name, allowance) in Self.primaryButtonAllowance {
            let file = try SourceScan.file(name)
            #expect(Self.primaryButtonCount(in: file) == allowance.limit, "\(name) 的主要按鈕數量變了,更新或移除例外")
            #expect(!allowance.reason.isEmpty)
        }
    }

    @Test("掃描器:數得出 primaryInlineButton 與 inlineButton(.primary)")
    func primaryCounterCountsBothSpellings() {
        let file = SourceFile(name: "Synthetic.swift", text: """
        Button("A") { a() }.primaryInlineButton()
        Button("B") { b() }.inlineButton(.primary)
        Button("C") { c() }.secondaryInlineButton()
        """)
        #expect(Self.primaryButtonCount(in: file) == 2)
    }

    // MARK: - role: .destructive 一律破壞性樣式

    static let destructiveStyleMarkers = [
        "destructiveListAction()", "destructiveInlineButton(", "destructiveSecondaryInlineButton(", "inlineButton(.destructive",
    ]

    /// 檔名 → 原因:控制層自己畫的破壞性鈕。
    static let destructiveExceptions: [String: String] = [
        "ComposerView.swift": "排隊中提示詞的「Delete」在輸入列上方,控制層,直接用 destructiveText",
        "StopBar.swift": "停止結果列的「Force Quit…」,控制層(#627),沿用系統 destructive",
    ]

    static func unstyledDestructiveButtons(in file: SourceFile) -> [String] {
        guard Self.destructiveExceptions[file.name] == nil else { return [] }
        return ListButtonScanner.scan(file, anywhere: true)
            .filter { $0.isDestructive }
            .filter { button in !Self.destructiveStyleMarkers.contains { button.text.contains($0) } }
            .map(\.location)
    }

    @Test("不在系統選單、對話框、toolbar 裡的 role: .destructive 按鈕,不論在清單內外都套破壞性樣式")
    func destructiveButtonsAlwaysStyled() {
        let buttons = ListButtonScanner.contentButtons().filter { $0.isDestructive }
        #expect(buttons.count >= 8, "掃描器找不到破壞性 Button(掃描規則壞了?)")
        let violations = SourceScan.files(.features).flatMap { Self.unstyledDestructiveButtons(in: $0) }
        #expect(violations.isEmpty, "破壞性按鈕要 .destructiveListAction()(清單列)或 destructiveInlineButton()／destructiveSecondaryInlineButton()(頁內按鈕):\n\(violations.joined(separator: "\n"))")
    }

    @Test("設定與帳號頁的破壞性入口(登出裝置、刪除會員、繼續刪除會員、移除主機、清除記錄)都在掃描範圍內")
    func settingsDestructiveButtonsAreScanned() {
        let destructive = ListButtonScanner.contentButtons().filter { $0.isDestructive }
        let titles = destructive.map { button in button.head.tokens.first(where: { token in token.kind == .string })?.text ?? "" }
        for title in ["Sign Out", "Delete Member", "Continue Deleting Member", "Remove Host", "Clear Records", "Remove"] {
            #expect(titles.contains(title), "掃描範圍內找不到破壞性按鈕「\(title)」(掃描規則壞了?)")
        }
    }

    @Test("例外清單不過期:檔案存在且仍有破壞性按鈕")
    func destructiveExceptionsAreStillNeeded() throws {
        for (name, reason) in Self.destructiveExceptions {
            let file = try SourceScan.file(name)
            #expect(!reason.isEmpty)
            #expect(file.contains("role: .destructive"), "\(name) 已經沒有 role: .destructive,從例外移除")
        }
    }

    @Test("掃描器:沒套破壞性樣式的按鈕會被抓到,選單、對話框、context menu 裡的與已套樣式的不算")
    func destructiveScannerCatchesMistakes() {
        let source = SourceFile(name: "Synthetic.swift", text: """
        struct Row: View {
            var body: some View {
                HStack {
                    if canSignOut {
                        Button("Bare", role: .destructive, action: go)
                            .accessibilityIdentifier("a")
                    }
                    Button("Styled", role: .destructive, action: go)
                        .destructiveListAction()
                    Button("Inline", role: .destructive, action: go)
                        .destructiveInlineButton()
                    Button("Soft", role: .destructive, action: go)
                        .destructiveSecondaryInlineButton()
                    Menu {
                        Button("InMenu", role: .destructive, action: go)
                    } label: { Text("More") }
                }
                .listContextMenu {
                    Button("InContext", role: .destructive, action: go)
                }
                .confirmationDialog("T", isPresented: $p) {
                    Button("InDialog", role: .destructive, action: go)
                }
                .alert("T", isPresented: $q) {
                    Button("InAlert", role: .destructive, action: go)
                }
            }
        }
        """)
        let violations = Self.unstyledDestructiveButtons(in: source)
        #expect(violations == ["Synthetic.swift:5"])
    }

    // MARK: - 不再使用的舊按鈕修飾已刪除

    static let retiredModifiers = ["filledGlassProminentButtonStyle", "glassOrNeutralDisabledButtonStyle", "GlassOrNeutralDisabledModifier"]

    @Test("無人使用的舊按鈕修飾已刪除")
    func retiredModifiersAreGone() {
        let files = SourceScan.files(.features)
        for name in Self.retiredModifiers {
            let hits = files.filter { file in file.tokens.contains { $0.text == name } }.map(\.name)
            #expect(hits.isEmpty, "\(name) 已無人使用,不要留著:\(hits.joined(separator: ", "))")
        }
    }

    @Test("每個自訂 ButtonStyle 至少有一處使用(定義之外)")
    func customButtonStylesAreUsed() {
        let files = SourceScan.files(.features)
        var unused: [String] = []
        for file in files {
            let declarations = file.all.matches(where: { tokens, index in
                index + 3 < tokens.count && tokens[index].text == "struct" && tokens[index + 2].text == ":" && tokens[index + 3].text == "ButtonStyle"
            })
            for declaration in declarations {
                let name = file.tokens[declaration.range.lowerBound + 1].text
                let references = files.reduce(0) { total, other in total + other.tokens.filter { $0.text == name }.count }
                if references < 2 { unused.append("\(file.name):\(declaration.line) \(name)") }
            }
        }
        #expect(unused.isEmpty, "沒人使用的 ButtonStyle,刪掉:\n\(unused.joined(separator: "\n"))")
    }
}
