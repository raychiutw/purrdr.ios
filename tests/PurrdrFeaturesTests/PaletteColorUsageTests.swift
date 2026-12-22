import Foundation
import Testing

/// 畫面的顏色只用色票(#1556、#1557):不直接寫系統色名、色碼或舊色彩型別。
/// 尚未改完的檔案列在 `pending`,之後每張票只能縮小它;例外寫 `// palette:exempt <原因>`(同一行或上一行)。
/// 以 token 比對:註解與字串字面值不算。
@Suite("色票用法守門")
struct PaletteColorUsageTests {
    /// 色票單一來源,不掃。
    static let source = "Palette.swift"

    /// 待改名單:尚有直接用色的檔案。改乾淨(或刪掉)就要從這裡拿掉。
    static let pending: Set<String> = [
        // MARK: #1558 聊天列表
        "AgentListView.swift",
        "AgentStatusAvatar.swift",
        "ChatRowView.swift",
        "NeedsYouBannerView.swift",
        "NeedsYouRow.swift",
        "SkeletonView.swift",
        "SpacesLayoutView.swift",
        "SpacesListView.swift",
        "StatusToneStyle.swift",
        "TopBarViews.swift",
        "UnreadBadgeAppearance.swift",
        // MARK: #1559 聊天泡泡
        "BlockTextSelection.swift",
        "ConversationListContentBuilder.swift",
        "ConversationView.swift",
        "MarkdownTextSegmentView.swift",
        "MarkdownView.swift",
        "PendingBubbleViews.swift",
        // MARK: #1560 泡泡裡外的區塊與卡片
        "AgentFileCardView.swift",
        "AgentFileThumbnailView.swift",
        "AgentImageCardView.swift",
        "AgentProgressViews.swift",
        "AgentRequestCardViews.swift",
        "CodeSyntaxPalette.swift",
        "DelegationViews.swift",
        "HTMLPreviewSheet.swift",
        "HostSentImageView.swift",
        "MathBlockView.swift",
        "MermaidBlockView.swift",
        "QuestionCardViews.swift",
        "ShellRunView.swift",
        "ToolOutputView.swift",
        "UserFileCardView.swift",
        "YouShouldKnowViews.swift",
        // MARK: #1561 輸入列與控制項
        "BrandSolid.swift",
        "ComposerImageViews.swift",
        "ComposerView.swift",
        "ConversationHeaderView.swift",
        "ConversationSearchField.swift",
        "ConversationUsageViews.swift",
        "FilledProminentButtonStyle.swift",
        "IconMonochrome.swift",
        "InlineButtonStyle.swift",
        "InputFieldTint.swift",
        "ModelCapsule.swift",
        "PermissionModeSection.swift",
        "PressableButtonStyle.swift",
        "PromptSuggestionView.swift",
        "RecentPhotoSource.swift",
        "SecretCheckViews.swift",
        "SendWhenDoneViews.swift",
        "SlashMenuView.swift",
        "StopBar.swift",
        "VideoAttachmentView.swift",
        // MARK: #1562 設定與帳號頁
        "AccountEntryViews.swift",
        "AppAppearance.swift",
        "AppLockViews.swift",
        "DemoModeViews.swift",
        "GeneralSettingsPages.swift",
        "HelpInfoButton.swift",
        "HostSyncSection.swift",
        "ListActionStyle.swift",
        "LiveActivitySettingsPage.swift",
        "MemberView.swift",
        "PlusCardView.swift",
        "PlusView.swift",
        "PushDevicesSection.swift",
        "SettingsTab.swift",
        "SettingsView.swift",
        "ThirdPartyLicensesView.swift",
        "WelcomeView.swift",
        // MARK: #1563 主機相關頁
        "AddHostGuideView.swift",
        "AgentIntegrationViews.swift",
        "AllowedFoldersView.swift",
        "ConnectionEditPage.swift",
        "ConnectionFailureView.swift",
        "ConnectionMethodsPage.swift",
        "DevicePublicKeyView.swift",
        "HerdrUpdate.swift",
        "HostAgentPages.swift",
        "HostEditorView.swift",
        "HostHomeSections.swift",
        "HostIconBadge.swift",
        "HostOverviewView.swift",
        "HostPushSection.swift",
        "HostServiceInstallView.swift",
        "HostServiceSection.swift",
        "HostServiceUpdateView.swift",
        "HostSubpages.swift",
        "HostTrustView.swift",
        "PairedDevicesSection.swift",
        "PairingCodeScanner.swift",
        "PushHostProfiles.swift",
        "RelayBindingSection.swift",
        "RelayPairingView.swift",
        "RelaySetupView.swift",
        "RelayUsageViews.swift",
        "RelayWarningLabel.swift",
        "TailscaleCheckView.swift",
        // MARK: #1564 收尾(流量、檔案、變更、終端機等其餘畫面)
        "AccessibleColors.swift",
        "AppSurface.swift",
        "ChangesView.swift",
        "CrashNoticeBanner.swift",
        "CrossHostUsageView.swift",
        "DataUsageCellularColor.swift",
        "DataUsageView.swift",
        "ErrorLabel.swift",
        "FileOperationsViews.swift",
        "FileTransferViews.swift",
        "FolderBrowserView.swift",
        "ImageViewer.swift",
        "Interruptions.swift",
        "NewChatView.swift",
        "PaneTerminalView.swift",
        "TerminalCompositionOverlay.swift",
        "TerminalKeyAppearance.swift",
        "TerminalStatusBarView.swift",
        "TextEditorView.swift",
        "UsageRingCard.swift",
        "WorkspaceActionsViews.swift",
    ]

    /// `.名稱` 寫法的系統色與階層樣式(隱含成員或 `Color.`／`UIColor.` 開頭;`color.red` 這種屬性不算)。
    static let systemColors: Set<String> = [
        "primary", "secondary", "tertiary", "quaternary", "quinary",
        "red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue", "indigo", "purple", "pink", "brown", "gray",
        "white", "black", "accentColor", "separator",
        "label", "secondaryLabel", "tertiaryLabel", "quaternaryLabel",
        "systemBackground", "secondarySystemBackground", "tertiarySystemBackground",
        "systemGroupedBackground", "secondarySystemGroupedBackground", "tertiarySystemGroupedBackground",
        "systemFill", "secondarySystemFill", "tertiarySystemFill", "quaternarySystemFill",
        "systemRed", "systemOrange", "systemYellow", "systemGreen", "systemBlue", "systemPink", "systemPurple",
        "systemGray", "systemGray2", "systemGray3", "systemGray4", "systemGray5", "systemGray6",
        "systemTeal", "systemMint", "systemIndigo", "systemBrown", "systemCyan", "lightGray", "darkGray", "magenta",
        "placeholderText", "opaqueSeparator", "darkText", "lightText",
    ]

    /// 名稱太常見、只在明寫顏色型別時算(`Color(.link)`、`UIColor.link`;`[.link: url]` 是屬性字串的 key)。
    static let typedOnlyColors: Set<String> = ["link"]

    /// 舊色彩型別與它們的 ShapeStyle 寫法(任何出現處)。
    static let oldTypes: Set<String> = [
        "AccessibleColors", "brandSolid", "softAccentFill", "prominentFill", "onProminentFill", "userBubbleFill",
        "secondaryText", "destructiveText", "destructiveButtonText", "destructiveButtonFill", "onDestructiveButtonFill",
        "statusNeedsYouText", "statusWorkingText", "neutralSelection", "appAccent", "commandText", "BrandColor",
        "DisabledProminentFill", "LightColorPair",
    ]

    /// `AppSurface` 的顏色成員(`pageContentWidth` 不是顏色)。
    static let surfaceMembers: Set<String> = [
        "page", "groupedPage", "card", "groupedRow", "inner", "sheet",
        "terminalKey", "terminalKeyPressed", "terminalKeyLocked", "terminalKeyLockedPressed",
    ]

    /// 以這些開頭加 `(` 就是在寫色碼。
    static let colorTypes: Set<String> = ["Color", "UIColor", "ThemeColor", "NSColor"]
    static let componentLabels: Set<String> = ["red", "white", "hex", "hue", "srgbRed", "displayP3Red", "cgColor"]

    static func violations(in file: SourceFile) -> [String] {
        let tokens = file.tokens
        func text(_ index: Int) -> String { tokens.indices.contains(index) ? tokens[index].text : "" }
        func isComponents(_ index: Int) -> Bool {
            componentLabels.contains(text(index)) || text(index) == "." && text(index + 1) == "sRGB"
        }
        var found: [String] = []
        for index in tokens.indices where tokens[index].kind == .identifier {
            let name = tokens[index].text
            var hit: String?
            if oldTypes.contains(name) {
                hit = name
            } else if name == "AppSurface", text(index + 1) == ".", surfaceMembers.contains(text(index + 2)) {
                hit = "AppSurface.\(text(index + 2))"
            } else if colorTypes.contains(name), text(index + 1) == "(", isComponents(index + 2) {
                hit = "\(name)(\(text(index + 2))"
            } else if colorTypes.contains(name), text(index + 1) == ".", text(index + 2) == "init", text(index + 3) == "(",
                      isComponents(index + 4) {
                hit = "\(name).init(\(text(index + 4))"
            } else if name == "init", text(index - 1) == ".", ["=", "(", ",", ":", "[", "return"].contains(text(index - 2)),
                      text(index + 1) == "(", ["red", "white", "hue"].contains(text(index + 2)) {
                hit = ".init(\(text(index + 2))"
            } else if typedOnlyColors.contains(name), text(index - 1) == ".", colorTypes.contains(text(index - 2))
                        || text(index - 2) == "(" && colorTypes.contains(text(index - 3)) {
                hit = ".\(name)"
            } else if text(index - 1) == ".", systemColors.contains(name) || name == "onAccent", isColorReference(tokens, dot: index - 1) {
                hit = ".\(name)"
            }
            guard let hit else { continue }
            let line = tokens[index].line
            if !isExempt(file, line: line) { found.append("\(file.name):\(line) \(hit)") }
        }
        return found
    }

    /// `.x` 是不是在指顏色:`Color.x`、`UIColor.x`、`ShapeStyle.x` 或隱含成員 `.x`。
    /// `palette(.onAccent)` 是色票 token;`role: .destructive`、`color.red`(屬性)不算。
    static func isColorReference(_ tokens: [SourceToken], dot: Int) -> Bool {
        guard dot > 0 else { return true }
        let previous = tokens[dot - 1]
        if previous.text == "(", dot >= 2, tokens[dot - 2].text == "palette" { return false }
        // `$0.label` 是屬性;`a?.label` 是 optional chaining(`label` 不會出現在三元運算的分支)。
        if previous.kind == .number || previous.text == "?" && tokens[dot + 1].text == "label" { return false }
        switch previous.kind {
        case .identifier:
            // 修飾鏈與型別後面的成員:只有顏色型別、`.fill`／`.background` 樣式與控制流關鍵字後面的隱含成員算。
            return ["Color", "UIColor", "ShapeStyle", "HierarchicalShapeStyle", "fill", "background", "return", "else", "in"].contains(previous.text)
        case .punctuation:
            return previous.text != ")" && previous.text != "]"
        default:
            return true
        }
    }

    static func isExempt(_ file: SourceFile, line: Int) -> Bool {
        file.comments.contains { comment in
            guard comment.line == line || comment.line == line - 1,
                  let marker = comment.text.range(of: "palette:exempt") else { return false }
            return !comment.text[marker.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private static func features() -> [SourceFile] {
        let files = SourceScan.files(.features)
        #expect(files.count > 100, "找不到 src/PurrdrFeatures 的原始碼")
        #expect(Set(files.map(\.name)).count == files.count, "檔名重複,待改名單要改用相對路徑")
        return files
    }

    @Test("名單外的畫面不直接用色")
    func newCodeUsesPalette() {
        let found = Self.features().filter { $0.name != Self.source && !Self.pending.contains($0.name) }
            .flatMap(Self.violations(in:))
        #expect(found.isEmpty, "改用 .palette(.…),例外寫 // palette:exempt <原因>:\n\(found.joined(separator: "\n"))")
    }

    @Test("待改名單不過期:每個檔案都存在而且還有直接用色")
    func pendingListIsCurrent() {
        let files = Dictionary(Self.features().map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let missing = Self.pending.filter { files[$0] == nil }.sorted()
        let clean = Self.pending.filter { name in files[name].map { Self.violations(in: $0).isEmpty } ?? false }.sorted()
        #expect(missing.isEmpty, "名單裡的檔案不存在,從名單拿掉:\(missing)")
        #expect(clean.isEmpty, "已經改乾淨,從名單拿掉:\(clean)")
    }

    @Test("掃描:各種直接用色的寫法", arguments: [
        ".foregroundStyle(.secondary)", ".foregroundStyle(Color.primary)", "let c = Color.white.opacity(0.3)",
        "x.tint(flag ? .red : .orange)", ".background(.fill.tertiary)", ".fill(.tertiary)", "return .black",
        "let u = UIColor.label", "UIColor(red: 0, green: 0, blue: 0, alpha: 1)", "Color(white: 0.5)",
        "Color(.sRGB, red: 1, green: 1, blue: 1)", "ThemeColor(red: 0x10, green: 0x10, blue: 0x10)",
        ".foregroundStyle(.secondaryText)", "AccessibleColors.accent.color", ".background(AppSurface.page)",
        ".fill(.brandSolid)", ".foregroundStyle(.onAccent)", "Color(.systemGray5)",
        ".foregroundStyle(.teal)", "Color(.systemTeal)", "UIColor.systemMint", "x.textColor = .systemIndigo", "Color(.systemCyan)",
        "Color(.systemBrown)", "UIColor.lightGray", "x.backgroundColor = .lightGray", "Color(uiColor: .darkGray)", "Color(.link)", "UIColor.link",
        "Color(.placeholderText)", "Color(.opaqueSeparator)", "UIColor.magenta", "Color.init(red: 1, green: 0, blue: 0)",
        "UIColor.init(white: 0, alpha: 1)", "let c: Color = .init(red: 1, green: 0, blue: 0)",
        "HierarchicalShapeStyle.secondary", "ShapeStyle.tertiary",
    ])
    func detects(code: String) {
        #expect(!Self.violations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "抓不到:\(code)")
    }

    @Test("掃描:色票寫法、非顏色用法、註解、字串與有原因的例外不算", arguments: [
        ".foregroundStyle(.palette(.onAccent))", ".foregroundStyle(.palette(.separator))", "Double(color.red)",
        "Button(role: .destructive) {}", "items.map { $0.label }", "workspace?.label", ".frame(maxWidth: AppSurface.pageContentWidth)", "// .secondary",
        #"let s = "Color.white .secondary""#, "x.foregroundStyle(.white) // palette:exempt 相機取景框",
        "// palette:exempt 相機取景框\nx.foregroundStyle(.white)", ".foregroundStyle(.tint)",
        "result.addAttributes([.link: url], range: range)", "case .link(let url): break", "run.link = URL(string: path)",
        "element.accessibilityTraits = .link", "if let link = instruction.link {}", "super.tintColor = newValue",
        "self.init(red: 1, green: 1, blue: 1)", "let p = Point.init(x: 1, y: 2)",
    ])
    func ignores(code: String) {
        #expect(Self.violations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "不該算:\(code)")
    }

    /// 綠色填色的寫法(`.tint(…)`、`.fill(…)`、`.background(…)` 或按鈕樣式的填色)。
    static let greenFills = ["prominentFill", "palette(.accent)"]
    static let onGreen: Set<String> = [".onProminentFill", ".palette(.onAccent)", ".onAccent"]

    /// 綠底旁的前景:離填色最近的 `foregroundStyle(…)` 要是 `on-accent`;固定綠(`brandSolid`)不得當填色。
    static func greenFillViolations(in file: SourceFile) -> [String] {
        let tokens = file.tokens.map(\.text)
        func argument(after index: Int) -> String {
            var depth = 0, result = ""
            for text in tokens[(index + 1)...] {
                if text == "(" { depth += 1; if depth == 1 { continue } }
                if text == ")" { depth -= 1; if depth == 0 { break } }
                result += text
            }
            return result
        }
        let calls = tokens.indices.filter { tokens.indices.contains($0 + 1) && tokens[$0 + 1] == "(" }
        let foregrounds = calls.filter { tokens[$0] == "foregroundStyle" }
        var found: [String] = []
        for index in calls where ["tint", "fill", "background"].contains(tokens[index]) {
            let value = argument(after: index)
            let line = file.tokens[index].line
            if value.contains("brandSolid") { found.append("\(file.name):\(line) 固定綠當填色") }
            guard greenFills.contains(where: value.contains) else { continue }
            let nearest = foregrounds.min { abs($0 - index) < abs($1 - index) }
            if nearest.map({ onGreen.contains(argument(after: $0)) }) != true {
                found.append("\(file.name):\(line) 綠底旁的前景不是 on-accent")
            }
        }
        return found
    }

    @Test("綠底填色一律配 on-accent,不用固定綠當底")
    func greenFillsPairWithOnAccent() {
        let files = Self.features()
        let found = files.flatMap(Self.greenFillViolations(in:))
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        let fills = files.flatMap { $0.tokens.filter { $0.text == "prominentFill" } }
        #expect(fills.count >= 5, "掃描器找不到綠底(掃描規則壞了?)")
    }

    @Test("綠底守門:抓得到別的前景與固定綠", arguments: [
        "x.foregroundStyle(.white).background(.prominentFill, in: .circle)",
        "x.buttonStyle(.borderedProminent).tint(.palette(.accent))",
        "x.tint(.palette(.accent)).foregroundStyle(.palette(.ink))",
        "x.foregroundStyle(.palette(.onAccent)).background(Color.brandSolid)",
        "Circle().fill(.brandSolid)",
    ])
    func detectsBadGreenFill(code: String) {
        #expect(!Self.greenFillViolations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "抓不到:\(code)")
    }

    @Test("綠底守門:成對的寫法與非填色不算", arguments: [
        "x.foregroundStyle(.onProminentFill).background(.prominentFill, in: .circle)",
        "x.tint(.palette(.accent)).foregroundStyle(.palette(.onAccent))",
        "icon.foregroundStyle(Color.brandSolid)", "x.tint(AccentTintStyle())",
    ])
    func allowsPairedGreenFill(code: String) {
        #expect(Self.greenFillViolations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "不該算:\(code)")
    }

    @Test("例外沒寫原因不算例外")
    func exemptNeedsReason() {
        #expect(!Self.violations(in: SourceFile(name: "S.swift", text: "x.foregroundStyle(.white) // palette:exempt")).isEmpty)
    }
}
