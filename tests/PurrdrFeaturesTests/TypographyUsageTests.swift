import Foundation
import Testing

/// 字型與行高的原始碼守門(#875、spec #874 §4):行高只由 text style 決定,字型一律經 `Typography.swift` 的 token。
///
/// 掃 `src/PurrdrFeatures` 與 `src/App`。規則:
/// - 文字不用 `.system(size:)`(修飾鏈起頭是 `Image` 的 SF Symbol 尺寸,或該行寫 `// typography:exempt <原因>` 才放行)。
/// - `UIFont.*SystemFont(ofSize:)`、UIFont 的 `.lineHeight`、`.leading(.tight／.loose)` 只在 `Typography.swift`(終端機例外也在那裡)。
/// - 不加自訂行高:`.lineSpacing`、`lineHeightMultiple`、`minimumLineHeight`、`maximumLineHeight`。
/// - 等寬文字經角色 token(`Font.purrdr`／`UIFont.purrdr`),不直接寫 `.monospaced()`／`design: .monospaced`。
/// - 終端機捲動一列的距離用格子高,不從字級估算(`TerminalScrollStepper(fontSize:)`)。
///
/// 現有違規登記在 `knownViolations`(spec §3 的編號),後續票修掉自己那幾筆就要從清單刪掉:
/// 實際命中與清單**逐筆、逐數量完全相等**才綠燈,所以清單只能隨修正變短,不會留下已不存在的項目(避免恆真)。
@Suite("字型與行高用法")
struct TypographyUsageTests {
    enum Rule: String, CaseIterable {
        case fixedPointSize = "文字用 .system(size:),丟掉 text style 的 leading"
        case uiKitFixedFont = "UIFont 以 pt 數建立(ofSize:),丟掉 text style 的 leading"
        case fontLineHeight = "UIFont.lineHeight 不含 leading,行距用 lineAdvance"
        case customLineHeight = "自訂行高(lineSpacing／lineHeightMultiple／min、max LineHeight／leading tight、loose)"
        case directMonospaced = "等寬文字直接寫 .monospaced(),要經角色 token"
        case terminalScrollFromFontSize = "終端機捲動步距從字級估算,要用格子高"
    }

    struct Violation: Hashable, CustomStringConvertible {
        /// spec #874 §3 的編號。
        var item: Int
        var rule: Rule
        var file: String
        var count: Int

        var description: String { "#\(item) \(file) ×\(count):\(rule.rawValue)" }
    }

    /// 只有 token 本身可以直接用的檔案。
    static let tokenFile = "Typography.swift"

    /// 現有違規(integration/0.56.0 @ 01ba48e1 盤點)。修掉就刪;不要為了綠燈加新的。
    static let knownViolations: [Violation] = [
        // #1 輸入列的行數與行高用 font.lineHeight(T2)
        Violation(item: 1, rule: .fontLineHeight, file: "ComposerView.swift", count: 2),
        // #2 Agent 訊息的行內程式碼 monospacedSystemFont(T3)
        Violation(item: 2, rule: .uiKitFixedFont, file: "MarkdownTextSegmentView.swift", count: 1),
        // #3 聊天列 session 標題、預覽寫死 pt(T4)
        Violation(item: 3, rule: .fixedPointSize, file: "ChatRowView.swift", count: 2),
        // #4 縮圖副檔名標籤寫死 11pt(T4)
        Violation(item: 4, rule: .fixedPointSize, file: "AgentFileThumbnailView.swift", count: 1),
        // #6 終端機捲動步距 = 字級 × 1.15(T5)
        Violation(item: 6, rule: .terminalScrollFromFontSize, file: "PaneTerminalView.swift", count: 2),
        // #10 等寬文字各頁自選字級(T6;含 #9 程式碼區塊、#11 輸入列 ghost 提示,值不變只換 token)
        Violation(item: 10, rule: .directMonospaced, file: "AddHostGuideView.swift", count: 5),
        Violation(item: 10, rule: .directMonospaced, file: "AgentFileCardView.swift", count: 3),
        Violation(item: 10, rule: .directMonospaced, file: "AgentIntegrationViews.swift", count: 2),
        Violation(item: 10, rule: .directMonospaced, file: "AgentRequestCardViews.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "BlockedPromptView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "ChangesView.swift", count: 4),
        Violation(item: 10, rule: .directMonospaced, file: "ComposerView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "ConversationView.swift", count: 3),
        Violation(item: 10, rule: .directMonospaced, file: "DelegationViews.swift", count: 3),
        Violation(item: 10, rule: .directMonospaced, file: "DevicePublicKeyView.swift", count: 3),
        Violation(item: 10, rule: .directMonospaced, file: "HostEditorView.swift", count: 5),
        Violation(item: 10, rule: .directMonospaced, file: "HostPushSection.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "HostServiceInstallView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "HostServiceUpdateView.swift", count: 2),
        Violation(item: 10, rule: .directMonospaced, file: "HostTrustView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "MarkdownView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "MathBlockView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "MermaidBlockView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "NewChatView.swift", count: 2),
        Violation(item: 10, rule: .directMonospaced, file: "PaneTerminalView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "QuestionCardViews.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "ShellRunView.swift", count: 2),
        Violation(item: 10, rule: .directMonospaced, file: "SlashMenuView.swift", count: 3),
        Violation(item: 10, rule: .directMonospaced, file: "SpacesLayoutView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "ThirdPartyLicensesView.swift", count: 1),
        Violation(item: 10, rule: .directMonospaced, file: "WorkspaceActionsViews.swift", count: 1),
    ]

    static var files: [SourceFile] { SourceScan.files(.features) + SourceScan.files(.app) }

    /// 一個檔案裡每條規則的命中位置。
    static func hits(in file: SourceFile) -> [Rule: [SourceMatch]] {
        var result: [Rule: [SourceMatch]] = [:]
        let isTokenFile = file.name == tokenFile

        result[.fixedPointSize] = file.matches(".system(size:").filter { !isExempt($0, in: file) }
        if !isTokenFile {
            result[.uiKitFixedFont] = [
                "systemFont(ofSize:", "boldSystemFont(ofSize:", "italicSystemFont(ofSize:",
                "monospacedSystemFont(ofSize:", "monospacedDigitSystemFont(ofSize:",
            ].flatMap { file.matches($0) }
            result[.fontLineHeight] = file.matches(".lineHeight")
            result[.directMonospaced] = [".monospaced()", "design: .monospaced", "withDesign(.monospaced)"].flatMap { file.matches($0) }
        }
        var custom = [".lineSpacing", "lineHeightMultiple", "minimumLineHeight", "maximumLineHeight"].flatMap { file.matches($0) }
        if !isTokenFile { custom += [".leading(.tight", ".leading(.loose"].flatMap { file.matches($0) } }
        result[.customLineHeight] = custom
        result[.terminalScrollFromFontSize] = file.matches("TerminalScrollStepper(fontSize:")
        return result.filter { !$0.value.isEmpty }
    }

    /// `.font(.system(size:))` 的修飾鏈起頭是 `Image`(SF Symbol 的尺寸,不是文字),或該行有 `typography:exempt` 註解。
    static func isExempt(_ match: SourceMatch, in file: SourceFile) -> Bool {
        if file.hasComment(containing: "typography:exempt", in: match.line ... match.line) { return true }
        let start = match.range.lowerBound
        guard start >= 3, file.tokens[start - 1].text == "(", file.tokens[start - 2].text == "font", file.tokens[start - 3].text == "." else {
            return false
        }
        let fontCall = SourceMatch(file: file.name, line: match.line, range: start - 3 ..< start - 1)
        return file.all.chainRoot(of: fontCall) == "Image"
    }

    static func actualViolations() -> [Violation: [SourceMatch]] {
        let known = Dictionary(knownViolations.map { (Key(rule: $0.rule, file: $0.file), $0.item) }, uniquingKeysWith: { first, _ in first })
        var result: [Violation: [SourceMatch]] = [:]
        for file in files {
            for (rule, matches) in hits(in: file) {
                let item = known[Key(rule: rule, file: file.name)] ?? 0
                result[Violation(item: item, rule: rule, file: file.name, count: matches.count)] = matches
            }
        }
        return result
    }

    struct Key: Hashable {
        var rule: Rule
        var file: String
    }

    @Test("掃描有效:找得到 Features 與 App 的原始檔")
    func scanFindsSources() {
        #expect(SourceScan.files(.features).count > 100)
        #expect(SourceScan.files(.app).count > 3)
        #expect(SourceScan.files(.features).contains { $0.name == Self.tokenFile }, "Typography.swift 不見了")
    }

    @Test("字型與行高只經 text style 與 token:實際違規與登記清單完全相等(清單只能隨修正變短)")
    func violationsMatchKnownList() {
        let actual = Self.actualViolations()
        let expected = Set(Self.knownViolations)
        let unexpected = actual.filter { !expected.contains($0.key) }
            .sorted { $0.key.file < $1.key.file }
            .map { "\($0.key)\n  " + SourceScan.report($0.value).replacingOccurrences(of: "\n", with: "\n  ") }
        let stale = expected.subtracting(actual.keys).sorted { $0.file < $1.file }.map(\.description)
        #expect(unexpected.isEmpty, "新的字型／行高違規(改用 Typography.swift 的 token;SF Symbol 尺寸放在 Image 的修飾鏈上):\n\(unexpected.joined(separator: "\n"))")
        #expect(stale.isEmpty, "清單裡這幾筆已不存在或數量變了,請更新 knownViolations:\n\(stale.joined(separator: "\n"))")
    }

    @Test("登記的違規恰好是 spec #874 §3 的 #1–#4、#6、#10(#5 終端機、#7 組字浮層已收進 token)")
    func knownViolationsAreSpecItems() {
        #expect(Set(Self.knownViolations.map(\.item)) == [1, 2, 3, 4, 6, 10])
    }

    @Test("Image 的 SF Symbol 尺寸放行,Text 的 .system(size:) 不放行")
    func symbolSizesAreExempt() {
        let file = SourceFile(name: "Sample.swift", text: """
        Image(systemName: "pawprint")
            .font(.system(size: 40))
        Text("Hi")
            .font(.system(size: 13))
        Text("Badge").font(.system(size: 11)) // typography:exempt 範例
        """)
        let lines = Self.hits(in: file)[.fixedPointSize]?.map(\.line)
        #expect(lines == [4])
    }

    @Test("token 檔以外不能直接建 UIFont pt 字型與讀 lineHeight")
    func tokenFileIsTheOnlyPlaceForFixedFonts() {
        let text = "let f = UIFont.monospacedSystemFont(ofSize: 13, weight: .regular); let h = f.lineHeight"
        let inView = Self.hits(in: SourceFile(name: "Sample.swift", text: text))
        let inToken = Self.hits(in: SourceFile(name: Self.tokenFile, text: text))
        #expect(inView[.uiKitFixedFont]?.count == 1)
        #expect(inView[.fontLineHeight]?.count == 1)
        #expect(inToken.isEmpty)
    }
}
