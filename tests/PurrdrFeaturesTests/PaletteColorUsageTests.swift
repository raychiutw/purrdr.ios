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
        "AccessibleColors.swift", "AccountEntryViews.swift", "AddHostGuideView.swift", "AgentFileCardView.swift",
        "AgentFileThumbnailView.swift", "AgentImageCardView.swift", "AgentIntegrationViews.swift", "AgentListView.swift",
        "AgentProgressViews.swift", "AgentRequestCardViews.swift", "AgentStatusAvatar.swift", "AllowedFoldersView.swift",
        "AppAppearance.swift", "AppLockViews.swift", "AppSurface.swift", "BlockTextSelection.swift", "BrandSolid.swift",
        "ChangesView.swift", "ChatRowView.swift", "CodeSyntaxPalette.swift", "ComposerImageViews.swift", "ComposerView.swift",
        "ConnectionEditPage.swift", "ConnectionFailureView.swift", "ConnectionMethodsPage.swift", "ConversationHeaderView.swift",
        "ConversationListContentBuilder.swift", "ConversationSearchField.swift", "ConversationUsageViews.swift",
        "ConversationView.swift", "CrashNoticeBanner.swift", "CrossHostUsageView.swift", "DataUsageCellularColor.swift",
        "DataUsageView.swift", "DelegationViews.swift", "DemoModeViews.swift", "DevicePublicKeyView.swift", "ErrorLabel.swift",
        "FileOperationsViews.swift", "FileTransferViews.swift", "FilledProminentButtonStyle.swift", "FolderBrowserView.swift",
        "GeneralSettingsPages.swift", "HTMLPreviewSheet.swift", "HelpInfoButton.swift", "HerdrUpdate.swift",
        "HostAgentPages.swift", "HostEditorView.swift", "HostHomeSections.swift", "HostIconBadge.swift",
        "HostOverviewView.swift", "HostPushSection.swift", "HostSentImageView.swift", "HostServiceInstallView.swift",
        "HostServiceSection.swift", "HostServiceUpdateView.swift", "HostSubpages.swift", "HostSyncSection.swift",
        "HostTrustView.swift", "IconMonochrome.swift", "ImageViewer.swift", "InlineButtonStyle.swift", "InputFieldTint.swift",
        "Interruptions.swift", "ListActionStyle.swift", "LiveActivitySettingsPage.swift", "MarkdownTextSegmentView.swift",
        "MarkdownView.swift", "MathBlockView.swift", "MemberView.swift", "MermaidBlockView.swift", "ModelCapsule.swift",
        "NeedsYouBannerView.swift", "NeedsYouRow.swift", "NewChatView.swift", "PairedDevicesSection.swift",
        "PairingCodeScanner.swift", "PaneTerminalView.swift", "PendingBubbleViews.swift", "PermissionModeSection.swift",
        "PlusCardView.swift", "PlusView.swift", "PressableButtonStyle.swift", "PromptSuggestionView.swift",
        "PushDevicesSection.swift", "PushHostProfiles.swift", "QuestionCardViews.swift", "RecentPhotoSource.swift",
        "RelayBindingSection.swift", "RelayPairingView.swift", "RelaySetupView.swift", "RelayUsageViews.swift",
        "RelayWarningLabel.swift", "SecretCheckViews.swift", "SendWhenDoneViews.swift", "SettingsTab.swift",
        "SettingsView.swift", "ShellRunView.swift", "SkeletonView.swift", "SlashMenuView.swift", "SpacesLayoutView.swift",
        "SpacesListView.swift", "StatusToneStyle.swift", "StopBar.swift", "TailscaleCheckView.swift",
        "TerminalCompositionOverlay.swift", "TerminalKeyAppearance.swift", "TerminalStatusBarView.swift", "TextEditorView.swift",
        "ThirdPartyLicensesView.swift", "ToolOutputView.swift", "TopBarViews.swift", "UnreadBadgeAppearance.swift",
        "UsageRingCard.swift", "UserFileCardView.swift", "VideoAttachmentView.swift", "WelcomeView.swift",
        "WorkspaceActionsViews.swift", "YouShouldKnowViews.swift",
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
    ]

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
        var found: [String] = []
        for index in tokens.indices where tokens[index].kind == .identifier {
            let name = tokens[index].text
            var hit: String?
            if oldTypes.contains(name) {
                hit = name
            } else if name == "AppSurface", text(index + 1) == ".", surfaceMembers.contains(text(index + 2)) {
                hit = "AppSurface.\(text(index + 2))"
            } else if colorTypes.contains(name), text(index + 1) == "(",
                      componentLabels.contains(text(index + 2)) || text(index + 2) == "." && text(index + 3) == "sRGB" {
                hit = "\(name)(\(text(index + 2))"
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
            return ["Color", "UIColor", "ShapeStyle", "fill", "background", "return", "else", "in"].contains(previous.text)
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
    ])
    func detects(code: String) {
        #expect(!Self.violations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "抓不到:\(code)")
    }

    @Test("掃描:色票寫法、非顏色用法、註解、字串與有原因的例外不算", arguments: [
        ".foregroundStyle(.palette(.onAccent))", ".foregroundStyle(.palette(.separator))", "Double(color.red)",
        "Button(role: .destructive) {}", "items.map { $0.label }", "workspace?.label", ".frame(maxWidth: AppSurface.pageContentWidth)", "// .secondary",
        #"let s = "Color.white .secondary""#, "x.foregroundStyle(.white) // palette:exempt 相機取景框",
        "// palette:exempt 相機取景框\nx.foregroundStyle(.white)", ".foregroundStyle(.tint)",
    ])
    func ignores(code: String) {
        #expect(Self.violations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "不該算:\(code)")
    }

    @Test("例外沒寫原因不算例外")
    func exemptNeedsReason() {
        #expect(!Self.violations(in: SourceFile(name: "S.swift", text: "x.foregroundStyle(.white) // palette:exempt")).isEmpty)
    }
}
