import Foundation
import Testing
@testable import PurrdrDesign
@testable import PurrdrFeatures

/// 色票模組 `PurrdrDesign` 的界線(#1594):色值與 token 是 internal、模組不依賴任何東西、可攜核心與上層功能 model 看不到它,
/// 暫時出口(`Transition.swift`,#1597 移除)只給轉接檔用。
@Suite("色票模組界線")
struct DesignBoundaryTests {
    static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func sources(_ folder: String) -> [(path: String, text: String)] {
        guard let walker = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { (String(url.path.dropFirst(root.path.count + 1)), $0) }
        }
    }

    /// 去掉行註解後的程式碼行。
    static func code(_ text: String) -> [String] {
        text.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.hasPrefix("//") }
    }

    static func files(in folder: String, matching predicate: (String) -> Bool) -> Set<String> {
        Set(sources(folder).filter { code($0.text).contains(where: predicate) }.map(\.path))
    }

    @Test("暫時出口只有轉接檔用得到")
    func transitionExportsAreUsedOnlyByAdapters() {
        #expect(Self.files(in: "src", matching: { $0.contains("TransitionPalette.") }) == [
            "src/PurrdrFeatures/Palette.swift", "src/PurrdrFeatures/AccessibleColors.swift",
            "src/PurrdrFeatures/DataUsageCellularColor.swift", "src/App/PurrdrWidgets/AgentWidgetViews.swift",
        ])
        #expect(Self.files(in: "src", matching: { $0.contains("ContrastPalette(named:") }) == [
            "src/PurrdrFeatures/AccessibleColors.swift", "src/PurrdrFeatures/Palette+Syntax.swift",
        ])
    }

    @Test("正式程式不用 @testable 或 @_spi")
    func productionCodeUsesNoBackDoor() {
        #expect(Self.files(in: "src", matching: { $0.hasPrefix("@testable import Purrdr") || $0.hasPrefix("@_spi") }).isEmpty)
    }

    @Test("色值與表格是 internal")
    func valuesAreInternal() {
        let exposed = Self.sources("src/PurrdrDesign").flatMap { file in
            Self.code(file.text).filter { line in
                line.contains(/^(public|package|open)\b.*\b(enum Token|struct TokenSpec|struct RGB|struct Shade|enum BrandColor|var spec|var shade|var elevatedShade)\b/)
            }.map { "\(file.path): \($0)" }
        }
        #expect(exposed.isEmpty, "\(exposed)")
    }

    @Test("PurrdrDesign 不依賴任何 Purrdr 模組")
    func designDependsOnNothing() throws {
        #expect(!Self.sources("src/PurrdrDesign").isEmpty)
        #expect(Self.files(in: "src/PurrdrDesign", matching: { $0.hasPrefix("import Purrdr") }).isEmpty)
        let manifest = try String(contentsOf: Self.root.appending(path: "Package.swift"), encoding: .utf8)
        let target = try #require(manifest.firstMatch(of: /\.target\(\s*name: "PurrdrDesign",(\s*)path:/), "PurrdrDesign 的 target 不得宣告 dependencies")
        _ = target
    }

    @Test("可攜核心與上層功能 model 不 import PurrdrDesign", arguments: [
        "src/PurrdrNotificationContent", "src/PurrdrCore", "src/PurrdrSSH", "src/PurrdrHTTPS", "src/PurrdrDemo", "src/PurrdrAgentFeatures",
    ])
    func lowerLayersDoNotSeeDesign(folder: String) {
        #expect(!Self.sources(folder).isEmpty)
        #expect(Self.files(in: folder, matching: { $0.hasSuffix("import PurrdrDesign") }).isEmpty)
    }

    @Test("色票清單的每個 PaletteToken 在表格裡都有同名的一筆,順序相同")
    func paletteTokensExistInTheTable() {
        #expect(PaletteToken.allCases.map(\.rawValue) == Token.allCases.prefix(PaletteToken.allCases.count).map(\.rawValue))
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

    @Test("兩個 composition root 都把品牌色注入 Demo 主機", arguments: ["ProductionEnvironment.swift", "UITestingEnvironment.swift"])
    func compositionRootsInjectPreviewColors(file: String) throws {
        let text = try String(contentsOf: Self.root.appending(path: "src/App/Purrdr/\(file)"), encoding: .utf8)
        #expect(text.contains("previewColors: DemoPreviewColors(light: BrandWebColor.light, dark: BrandWebColor.dark)"))
    }
}
