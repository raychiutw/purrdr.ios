import Foundation
import PurrdrCore
@testable import PurrdrDesign
import PurrdrTestSupport
import Testing

/// 色票收尾(#1564、#1613)的決定:寫成關係與規則,不比對色碼。
@Suite("色票收尾")
struct RemainingColorTests {
    typealias Appearance = TokenContrastTests.Appearance
    static let white = ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF)
    static let black = ThemeColor(red: 0, green: 0, blue: 0)

    static func token(_ name: String) throws -> Token { try #require(Token(rawValue: name), "表格沒有 \(name)") }

    static func color(_ token: Token, _ appearance: Appearance) -> ThemeColor {
        TokenContrastTests.color(token, appearance, elevated: false)
    }

    /// 色相(0…360)。
    static func hue(_ color: ThemeColor) -> Double {
        let (r, g, b) = (Double(color.red), Double(color.green), Double(color.blue))
        let top = max(r, g, b), span = top - min(r, g, b)
        guard span > 0 else { return 0 }
        let sector = top == r ? (g - b) / span : top == g ? (b - r) / span + 2 : (r - g) / span + 4
        return (sector * 60 + 360).truncatingRemainder(dividingBy: 360)
    }

    @Test("流量圖行動網路跟 `accent-text` 同值,不是系統綠(#1613)")
    func cellularFollowsAccentText() {
        for appearance in Appearance.allCases {
            #expect(Self.color(.dataUsageCellular, appearance) == Self.color(.accentText, appearance), "\(appearance)")
        }
    }

    @Test("流量圖行動網路與 Wi-Fi 色相不同,Wi-Fi 是頭像藍的色相")
    func cellularAndWifiDiffer() {
        for appearance in Appearance.allCases {
            let wifi = Self.hue(Self.color(.dataUsageWifi, appearance))
            #expect(abs(wifi - Self.hue(Self.color(.dataUsageCellular, appearance))) > 30, "\(appearance)")
            #expect(abs(wifi - Self.hue(Self.color(.avatar2, appearance))) < 3, "\(appearance)")
        }
    }

    @Test("開關開啟底色:增加對比時白色滑鈕 ≥ 3:1,深色增加對比與使用者泡泡同值")
    func switchFill() throws {
        let fill = try Self.token("switch-on")
        for appearance in [Appearance.lightHighContrast, .darkHighContrast] {
            #expect(Self.white.contrastRatio(with: Self.color(fill, appearance)) >= 3, "\(appearance)")
        }
        #expect(Self.color(fill, .darkHighContrast) == Self.color(.bubbleUser, .darkHighContrast))
        for appearance in [Appearance.light, .dark] {
            #expect(Self.color(fill, appearance) == Self.color(.accent, .light), "一般外觀仍是 App 綠 \(appearance)")
        }
    }

    @Test("深色綠底是 App 綠同一個色系加深:色相相同、比淺色暗,在深色底上仍分得出來")
    func darkAccentIsDeeperInTheSameFamily() {
        let light = Self.color(.accent, .light), dark = Self.color(.accent, .dark)
        #expect(abs(Self.hue(light) - Self.hue(dark)) < 1)
        #expect(dark.contrastRatio(with: Self.black) < light.contrastRatio(with: Self.black))
        for surface in [Token.page, .surfaceChat, .surfaceCard, .surfaceField, .bubbleAgent] {
            #expect(dark.contrastRatio(with: Self.color(surface, .dark)) >= 3, "\(surface.rawValue)")
        }
    }

    /// 動態島與鎖定畫面深色的底不是 App 的頁面底:以純黑另外驗。
    @Test("小工具的狀態色在純黑底(動態島)上看得清楚", arguments: [Token.statusNeedsYou, .statusWorking, .statusIdle])
    func statusOnBlack(token: Token) {
        for (appearance, minimum) in [(Appearance.dark, 4.5), (.darkHighContrast, 7)] {
            #expect(Self.color(token, appearance).contrastRatio(with: Self.black) >= minimum, "\(token.rawValue) \(appearance)")
        }
    }

    static func widgetSources() -> [SourceFile] {
        SourceScan.files(in: ColorHexGuardTests.root.appending(path: "src/App/PurrdrWidgets"))
    }

    @Test("小工具與即時動態不直接用系統色、黑白,顏色讀同一張表(不走字串出口)")
    func widgetsUseTheTable() {
        let files = Self.widgetSources()
        #expect(files.count >= 4)
        let found = files.flatMap(PaletteColorUsageTests.violations(in:))
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        // 頭像用色票的 `avatar-N`,不是只給小工具的另一組色。
        #expect(files.allSatisfy { !$0.tokens.contains { $0.text.contains("widget-avatar") } })
    }

    /// `….color.opacity(0.x)`、`.palette(.x).opacity(0.x)`、`Color.white.opacity(0.x)`:固定的不透明度收進表格。
    /// 隨狀態變的 `.opacity(條件 ? 1 : 0)` 與拖曳中的漸淡不是顏色,不算。
    /// 在顏色上疊固定的不透明度:引數是數字,或在兩個固定值之間切換的三元式;跟著拖曳量算的不算。
    static func literalColorOpacity(in file: SourceFile) -> [Int] {
        let tokens = file.tokens
        func text(_ index: Int) -> String { tokens.indices.contains(index) ? tokens[index].text : "" }
        func isFixed(_ open: Int) -> Bool {
            guard let close = SourceScanner.closer(of: open, in: tokens) else { return false }
            let argument = tokens[(open + 1) ..< close]
            return argument.count == 1 && argument.first?.kind == .number || argument.contains { $0.text == "?" }
                && argument.contains { $0.kind == .number }
        }
        return tokens.indices.filter { index in
            guard text(index) == "opacity", text(index - 1) == ".", text(index + 1) == "(", isFixed(index + 1) else { return false }
            if ["color", "uiColor", "white", "black"].contains(text(index - 2)) { return true }
            // `.palette(.x).opacity(`
            return text(index - 2) == ")" && text(index - 5) == "(" && text(index - 6) == "palette"
        }.map { tokens[$0].line }
    }

    @Test("掃描:固定的顏色不透明度", arguments: [
        "x.fill(.palette(.ink).opacity(0.1))", "x.background(Token.ink.color.opacity(0.25))", "Color.white.opacity(0.3)",
        "x.fill(Color.palette(.ink).opacity(isOn ? 0.5 : 1))", "x.fill(PaletteColor.ink.uiColor.opacity(0.2))",
    ])
    func detectsOpacity(code: String) {
        #expect(!Self.literalColorOpacity(in: SourceFile(name: "S.swift", text: code)).isEmpty, "\(code)")
    }

    @Test("掃描:狀態與拖曳的不透明度不算", arguments: [
        "x.opacity(isSelected ? 1 : 0)", "Color.palette(.mediaBackdrop).opacity(1 - drag / 600)", "x.opacity(0.35)",
    ])
    func ignoresStateOpacity(code: String) {
        #expect(Self.literalColorOpacity(in: SourceFile(name: "S.swift", text: code)).isEmpty, "\(code)")
    }

    @Test("畫面的顏色不自己疊固定的不透明度")
    func screensDoNotMixOpacity() {
        let found = PaletteColorUsageTests.screenFiles.flatMap { file in
            Self.literalColorOpacity(in: file).map { "\(file.name):\($0)" }
        }
        #expect(found.isEmpty, "不透明度收進色票表格:\(found)")
    }
}

/// 已刪掉的顏色型別與色票不得復活(整個 `src/`,含小工具與核心)。
@Suite("舊顏色型別不復活")
struct RetiredColorNamesTests {
    static let retired: Set<String> = [
        "AccessibleColors", "AppSurface", "dataUsageCellularColor", "DataUsageColors", "secondaryText", "destructiveText",
        "brandSolid", "softAccentFill", "prominentFill", "onProminentFill", "userBubbleFill", "widgetAvatar1", "accentTint",
        "photoMarkOpacity", "fillInTintOpacity",
        // 色票搬移期間的暫時出口、轉接與字串鍵取色(#1594),#1597 刪掉。
        "TransitionPalette", "TransitionColor", "TransitionRGB", "TransitionShade", "TransitionAppearance", "TransitionResolved",
        "PaletteToken", "ContrastPalette", "LightColorPair", "CodeSyntaxPalette", "WidgetColor",
    ]

    static func hits(in files: [SourceFile]) -> [String] {
        files.flatMap { file in
            file.tokens.filter { $0.kind == .identifier && retired.contains($0.text) }.map { "\(file.name):\($0.line) \($0.text)" }
        }
    }

    @Test("src/ 沒有舊名稱")
    func goneFromSources() throws {
        let sources = try SourceTree.swiftSources(under: ColorHexGuardTests.root.appending(path: "src"))
        #expect(sources.count > 300)
        // 只有位元組裡出現舊名稱的檔案才切 token。
        let files = sources.filter { source in Self.retired.contains(where: source.contains) }
            .map { SourceFile(name: $0.url.lastPathComponent, text: $0.text) }
        let found = Self.hits(in: files)
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }

    @Test("掃描:抓得到舊名稱,註解與字串不算")
    func detects() {
        #expect(!Self.hits(in: [SourceFile(name: "S.swift", text: "x.foregroundStyle(.secondaryText)")]).isEmpty)
        #expect(Self.hits(in: [SourceFile(name: "S.swift", text: "// secondaryText\nlet s = \"AppSurface\"")]).isEmpty)
    }
}
