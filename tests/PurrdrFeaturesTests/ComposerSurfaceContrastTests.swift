import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 輸入列周邊的字在它實際的底上(#1561):停止列(玻璃)、斜線選單(聊天底與標示列)、附加面板(半高 sheet 玻璃)。
@Suite("輸入列周邊對比")
struct ComposerSurfaceContrastTests {
    static func minimum(_ appearance: PaletteTests.Appearance) -> Double { appearance.isHighContrast ? 7 : 4.5 }

    static func expectReadable(_ token: PaletteToken, on hexes: [String], _ appearance: PaletteTests.Appearance, _ place: String) throws {
        for hex in hexes {
            let fill = try #require(ThemeColor(hex: "#" + hex))
            let ratio = appearance.value(of: token.values).contrastRatio(with: fill)
            #expect(ratio >= minimum(appearance), "\(place):\(token.rawValue) 對 \(hex) \(appearance) 只有 \(ratio)")
        }
    }

    @Test("停止列的字在量到的玻璃上達標", arguments: [PaletteToken.ink, .inkSecondary, .destructive])
    func stopBar(token: PaletteToken) throws {
        for (appearance, fills) in PaletteTests.glassCards {
            try Self.expectReadable(token, on: fills, appearance, "停止列")
        }
    }

    @Test("斜線選單的字在聊天底與標示列上達標", arguments: [PaletteToken.ink, .inkSecondary])
    func slashMenu(token: PaletteToken) throws {
        let file = try SourceScan.file("SlashMenuView.swift")
        #expect(file.contains(".palette(.surfaceChat)") && file.contains(".palette(.surfaceField)"), "底色改了要跟著改這條")
        for background in [PaletteToken.surfaceChat, .surfaceField] {
            for appearance in PaletteTests.Appearance.allCases {
                let ratio = appearance.value(of: token.values).contrastRatio(with: appearance.value(of: background.values))
                #expect(ratio >= Self.minimum(appearance), "\(token.rawValue) 對 \(background.rawValue) \(appearance) 只有 \(ratio)")
            }
        }
    }

    /// 半高 sheet 玻璃在模擬器截圖上量到的底色範圍(聊天上面)。
    static let sheetGlass: [(PaletteTests.Appearance, [String])] = [
        (.light, ["DEDEDF", "F2F2F7"]), (.lightHighContrast, ["DEDEDF", "F2F2F7"]),
        (.dark, ["202020", "3C3C3C"]), (.darkHighContrast, ["202020", "3C3C3C"]),
    ]

    @Test("附加面板直接寫在玻璃上的字用 ink,對量到的玻璃達標")
    func attachPanel() throws {
        let panel = try #require(try SourceScan.file("ComposerImageViews.swift").declaration("struct", "AttachPanel"))
        #expect(!panel.contains(".foregroundStyle(.palette(.inkSecondary))"), "玻璃上的次要灰在深色不到 4.5:1")
        for (appearance, fills) in Self.sheetGlass {
            try Self.expectReadable(.ink, on: fills, appearance, "附加面板")
        }
    }
}
