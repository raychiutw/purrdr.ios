import PurrdrCore
@testable import PurrdrFeatures
import Testing
@testable import PurrdrDesign

/// 輸入列周邊的字在它實際的底上(#1561):停止列(玻璃)、斜線選單(聊天底與標示列)、附加面板(半高 sheet 玻璃)。
@Suite("輸入列周邊對比")
struct ComposerSurfaceContrastTests {
    static func minimum(_ appearance: PaletteTests.Appearance) -> Double { appearance.isHighContrast ? 7 : 4.5 }

    static func expectReadable(_ token: Token, on hexes: [String], _ appearance: PaletteTests.Appearance, _ place: String) throws {
        for hex in hexes {
            let fill = try #require(ThemeColor(hex: "#" + hex))
            let ratio = appearance.value(of: token.values).contrastRatio(with: fill)
            #expect(ratio >= minimum(appearance), "\(place):\(token.rawValue) 對 \(hex) \(appearance) 只有 \(ratio)")
        }
    }

    @Test("停止列的字在量到的玻璃上達標", arguments: [Token.ink, .inkSecondary, .destructive])
    func stopBar(token: Token) throws {
        for (appearance, fills) in PaletteTests.glassCards {
            try Self.expectReadable(token, on: fills, appearance, "停止列")
        }
    }

    @Test("斜線選單的字在聊天底與標示列上達標", arguments: [Token.ink, .inkSecondary])
    func slashMenu(token: Token) throws {
        let file = try SourceScan.file("SlashMenuView.swift")
        #expect(file.contains(".panel(") && file.contains("surfaceMark(.chip)"), "底色改了要跟著改這條")
        #expect(surfaceStyle(for: .panel, on: .chat, in: .chat).fill == .surfaceChat && SurfaceMark.chip.token == .surfaceField)
        for background in [Token.surfaceChat, .surfaceField] {
            for appearance in PaletteTests.Appearance.allCases {
                let ratio = appearance.value(of: token.values).contrastRatio(with: appearance.value(of: background.values))
                #expect(ratio >= Self.minimum(appearance), "\(token.rawValue) 對 \(background.rawValue) \(appearance) 只有 \(ratio)")
            }
        }
    }

    /// 半高 sheet 玻璃在模擬器截圖上量到的底色範圍(聊天上面)。
    static let sheetGlass: [(PaletteTests.Appearance, [String])] = [
        (.light, ["DADADA", "F2F2F7"]), (.lightHighContrast, ["E6E6E6", "F2F2F7"]),
        (.dark, ["202020", "3C3C3C"]), (.darkHighContrast, ["1C1C1C", "3C3C3C"]),
    ]

    @Test("附加面板直接寫在玻璃上的字用 ink,對量到的玻璃達標")
    func attachPanel() throws {
        let panel = try #require(try SourceScan.file("ComposerImageViews.swift").declaration("struct", "AttachPanel"))
        #expect(panel.contains(".sheetGlassText()") && !panel.contains("palette(.ink"), "玻璃上的字經共用的 sheetGlassText()")
        for (appearance, fills) in Self.sheetGlass {
            try Self.expectReadable(.ink, on: fills, appearance, "附加面板")
        }
    }

    /// 聊天各 sheet 的區段標題與註腳直接畫在玻璃上;系統預設的次要灰實測淺色只有 3.15:1。
    static let glassSheetFiles = [
        "ConversationUsageViews.swift", "ModelCapsule.swift", "PermissionModeSection.swift", "SecretCheckViews.swift",
    ]

    @Test("聊天 sheet 的區段標題與註腳用 sheetGlassText()(ink)", arguments: glassSheetFiles)
    func headersAndFooters(name: String) throws {
        let file = try SourceScan.file(name)
        let tokens = file.tokens
        var found = 0
        for index in tokens.indices where ["header", "footer"].contains(tokens[index].text) {
            guard index + 2 < tokens.count, tokens[index + 1].text == ":", tokens[index + 2].text == "{",
                  let end = SourceScanner.closer(of: index + 2, in: tokens) else { continue }
            found += 1
            let body = SourceSlice(file: file.name, tokens: Array(tokens[(index + 2)...end]))
            #expect(body.contains(".sheetGlassText()"), "\(name):\(tokens[index].line) \(tokens[index].text) 沒有 sheetGlassText()")
        }
        #expect(found > 0, "\(name) 掃不到 header／footer(掃描規則壞了?)")
        #expect(!file.contains("Section(\""), "\(name):字串標題的 Section 改不了顏色,用 header:")
    }

    @Test("sheetGlassText 是 ink,對量到的玻璃達標")
    func sheetGlassTextIsInk() throws {
        let file = try SourceScan.file("AppContainers.swift")
        #expect(file.contains("func sheetGlassText() -> some View { foregroundStyle(.palette(.ink)) }"))
        for (appearance, fills) in Self.sheetGlass {
            try Self.expectReadable(.ink, on: fills, appearance, "sheet 標題與註腳")
        }
    }
}
