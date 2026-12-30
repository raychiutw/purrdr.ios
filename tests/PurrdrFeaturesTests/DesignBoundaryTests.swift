import Foundation
import PurrdrTestSupport
import Testing
@testable import PurrdrDesign
@testable import PurrdrFeatures

/// 色票模組 `PurrdrDesign` 的界線(#1594):色值與 token 是 internal、模組不依賴任何東西、可攜核心與上層功能 model 看不到它,
/// 畫面只挑得到公開的角色(`PaletteColor`、`SurfaceMark`……),沒有字串鍵取色。
@Suite("色票模組界線")
struct DesignBoundaryTests {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func sources(_ folder: String) -> [(path: String, text: String)] {
        ((try? SourceTree.swiftSources(under: root.appending(path: folder))) ?? []).map {
            (String($0.url.path.dropFirst(root.path.count + 1)), $0.text)
        }
    }

    /// 去掉行註解後的程式碼行。
    static func code(_ text: String) -> [String] {
        text.byteLines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("//") }
    }

    /// `mentioning`:命中的行一定含有的固定字串;整個檔案沒有就不切行。
    static func files(in folder: String, mentioning literal: String, matching predicate: (String) -> Bool) -> Set<String> {
        Set(sources(folder).filter { $0.text.containsBytes(literal) && code($0.text).contains(where: predicate) }.map(\.path))
    }

    @Test("正式程式不用 @testable 或 @_spi")
    func productionCodeUsesNoBackDoor() {
        for literal in ["@testable import Purrdr", "@_spi"] {
            #expect(Self.files(in: "src", mentioning: literal, matching: { $0.hasPrefix(literal) }).isEmpty)
        }
    }

    @Test("色值與表格是 internal")
    func valuesAreInternal() {
        let exposed = Self.sources("src/PurrdrDesign").flatMap { file in
            Self.code(file.text).filter { line in
                line.contains(/^(public|package|open)\b.*\b(enum Token|struct TokenSpec|struct RGB|struct Shade|enum BrandColor|enum ColorRole|enum SystemColor|enum ResolvedColor|struct Appearance|var spec|var shade|var elevatedShade|var token)\b/)
            }.map { "\(file.path): \($0)" }
        }
        #expect(exposed.isEmpty, "\(exposed)")
    }

    @Test("PurrdrDesign 不依賴任何 Purrdr 模組")
    func designDependsOnNothing() throws {
        #expect(!Self.sources("src/PurrdrDesign").isEmpty)
        #expect(Self.files(in: "src/PurrdrDesign", mentioning: "import Purrdr", matching: { $0.hasPrefix("import Purrdr") }).isEmpty)
        let manifest = try String(contentsOf: Self.root.appending(path: "Package.swift"), encoding: .utf8)
        let target = try #require(manifest.firstMatch(of: /\.target\(\s*name: "PurrdrDesign",(\s*)path:/), "PurrdrDesign 的 target 不得宣告 dependencies")
        _ = target
    }

    @Test("可攜核心與上層功能 model 不 import PurrdrDesign", arguments: [
        "src/PurrdrNotificationContent", "src/PurrdrCore", "src/PurrdrSSH", "src/PurrdrHTTPS", "src/PurrdrDemo", "src/PurrdrAgentFeatures",
    ])
    func lowerLayersDoNotSeeDesign(folder: String) {
        #expect(!Self.sources(folder).isEmpty)
        #expect(Self.files(in: folder, mentioning: "import PurrdrDesign", matching: { $0.hasSuffix("import PurrdrDesign") }).isEmpty)
    }

    @Test("畫面能挑的角色對到同名的 token,順序同表格;底色挑不到")
    func rolesMatchTheTable() {
        // 底色不在 `PaletteColor`(#1596):其餘名稱與順序和表格一致。
        let surfaces: Set<Token> = [
            .page, .surfaceChat, .surfaceCard, .surfaceField, .surfaceList, .surfaceSelected, .surfaceInset, .surfaceRaised,
            .bubbleUser, .bubbleAgent, .disabledFill,
            // 只由 `PurrdrDesign` 的修飾用到。
            .switchOn, .terminalKey, .terminalKeyPressed, .terminalKeyLocked, .terminalKeyLockedPressed,
            // 只給匯出檔(桌面版,#1711、#1730),iOS 畫面不用。
            .inkPlaceholder, .capsuleWash, .destructiveWash,
            .diffAddedWash, .diffRemovedWash,
        ]
        #expect(PaletteColor.allCases.map(\.token) == Token.allCases.filter { !surfaces.contains($0) })
        #expect(PaletteColor.allCases.allSatisfy { "\($0)" == "\($0.token)" })
    }

    @Test("每一筆都有用途說明;前景出現的底與分層的底都是底色")
    func everyTokenSpecIsComplete() {
        for token in Token.allCases {
            let spec = token.spec
            #expect(!spec.usage.isEmpty, "\(token.rawValue)")
            for background in spec.on + (spec.standsOut?.from ?? []) {
                #expect(background.spec.role == .surface, "\(token.rawValue) 的底 \(background.rawValue)")
            }
        }
    }

    /// 畫面取色的檔案:功能模組與小工具。
    static func screenSources() -> [(path: String, text: String)] {
        sources("src/PurrdrFeatures") + sources("src/App/PurrdrWidgets")
    }

    @Test("畫面不自己挑外觀、不帶備援值:顏色一律由角色取得")
    func screensDoNotPickAppearances() {
        let picks = Self.screenSources().flatMap { file in
            // 命中的行一定含 `Color(`;Swift Regex 在 Debug 建置下很慢,先快篩(#1625)。
            Self.code(file.text).filter { $0.containsBytes("Color(") }.filter { line in
                line.contains(/\b(UI|NS)?Color\((uiColor: *)?[A-Za-z0-9_.()\[\]": -]*\.(light|dark|lightHighContrast|darkHighContrast|normal|highContrast)\b/)
            }.map { "\(file.path): \($0)" }
        }
        #expect(picks.isEmpty, "改用 `.palette(…)`:\n\(picks.joined(separator: "\n"))")
    }

    @Test("公開的品牌 hex 只給後台 wire、Demo 預覽頁與 UI 測試假後台,畫面不得拿來組色")
    func brandHexIsOnlyForWireAndPreview() {
        #expect(Self.files(in: "src", mentioning: "BrandHex", matching: { $0.containsBytes("BrandHex") }) == [
            "src/PurrdrDesign/BrandHex.swift", "src/PurrdrFeatures/PushHostProfiles.swift", "src/App/Purrdr/ProductionEnvironment.swift",
            "src/App/Purrdr/UITestingEnvironment.swift", "src/App/Purrdr/UITestingBackendTransport.swift",
        ])
        let allowed = [
            "src/PurrdrFeatures/PushHostProfiles.swift": "static let accent = BrandHex.light",
            "src/App/Purrdr/ProductionEnvironment.swift": "previewColors: DemoPreviewColors(light: BrandHex.light, dark: BrandHex.dark)",
            "src/App/Purrdr/UITestingEnvironment.swift": "previewColors: DemoPreviewColors(light: BrandHex.light, dark: BrandHex.dark)",
            "src/App/Purrdr/UITestingBackendTransport.swift": #""color": BrandHex.light"#,
        ]
        for file in Self.sources("src") {
            guard let expected = allowed[file.path] else { continue }
            let other = Self.code(file.text).filter { $0.containsBytes("BrandHex") && !$0.contains(expected) }
            #expect(other.isEmpty, "\(file.path): \(other)")
        }
        // 送後台的圖示色只用在 wire 的型別上。
        #expect(Self.files(in: "src", mentioning: "PushHostIconColor", matching: { $0.containsBytes("PushHostIconColor") }) == ["src/PurrdrFeatures/PushHostProfiles.swift"])
    }

    @Test("兩個 composition root 都把品牌色注入 Demo 主機", arguments: ["ProductionEnvironment.swift", "UITestingEnvironment.swift"])
    func compositionRootsInjectPreviewColors(file: String) throws {
        let text = try String(contentsOf: Self.root.appending(path: "src/App/Purrdr/\(file)"), encoding: .utf8)
        #expect(text.contains("previewColors: DemoPreviewColors(light: BrandHex.light, dark: BrandHex.dark)"))
    }
}
