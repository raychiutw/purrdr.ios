import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 輸入列與控制項的填色(#1561):停用與中性控制是 `disabled-fill`／`surface-field` 底加 `separator` 邊(`controlFill`)。
@Suite("停用與中性控制填色")
struct ControlFillTests {
    /// 按鈕會放在上面的底:頁面、聊天、清單列、卡片、區塊。
    static let backgrounds: [PaletteToken] = [.page, .surfaceChat, .surfaceList, .surfaceCard, .surfaceRaised]

    /// 分得出形狀:填色或邊線任一對底 ≥ 1.1(與色票的底色分辨門檻相同)。
    static func standsOut(_ fill: ThemeColor, border: ThemeColor, on background: ThemeColor) -> Bool {
        max(fill.contrastRatio(with: background), border.contrastRatio(with: background)) >= 1.1
    }

    @Test("停用與中性填色在每種底上看得出形狀(四種外觀 × 一般與深色 sheet)", arguments: [PaletteToken.disabledFill, .surfaceField])
    func visibleOnSurfaces(fill: PaletteToken) {
        for background in Self.backgrounds {
            for (appearance, elevated) in PaletteTests.levels {
                #expect(
                    Self.standsOut(
                        PaletteTests.value(fill, appearance, elevated: elevated),
                        border: PaletteTests.value(ControlFill.border, appearance, elevated: elevated),
                        on: PaletteTests.value(background, appearance, elevated: elevated)),
                    "\(fill.rawValue) 在 \(background.rawValue) \(appearance) elevated=\(elevated) 分不出來")
            }
        }
    }

    @Test("玻璃輸入列上看得出形狀,停用的字仍到門檻")
    func visibleOnGlass() throws {
        for (appearance, fills) in PaletteTests.glassCards {
            for hex in fills {
                let glass = try #require(ThemeColor(hex: "#" + hex))
                for fill in [PaletteToken.disabledFill, .surfaceField] {
                    #expect(Self.standsOut(appearance.value(of: fill.values), border: appearance.value(of: ControlFill.border.values), on: glass),
                            "\(fill.rawValue) 在玻璃 \(hex) \(appearance) 分不出來")
                }
            }
        }
    }

    @Test("淺色的停用底是欄位灰 #E3E3E8")
    func lightDisabledFill() {
        #expect(PaletteToken.disabledFill.values.light == ThemeColor(red: 0xE3, green: 0xE3, blue: 0xE8))
    }

    @Test("停用樣式(膠囊與圓形)與輸入列圓鈕都經 controlFill")
    func stylesUseControlFill() throws {
        let capsule = try #require(try SourceScan.file("FilledProminentButtonStyle.swift").declaration("struct", "DisabledProminentButtonStyle"))
        #expect(capsule.contains(".controlFill(.disabledFill, in: Capsule())"))
        #expect(capsule.contains(".foregroundStyle(.palette(.inkSecondary))"))
        let circle = try #require(try SourceScan.file("BrandSolid.swift").declaration("struct", "NeutralDisabledCircleButtonStyle"))
        #expect(circle.contains(".controlFill(.disabledFill, in: Circle())"))
        let composer = try SourceScan.file("ComposerView.swift")
        #expect(try #require(composer.declaration("struct", "ComposerSendButton")).contains("NeutralDisabledCircleButtonStyle()"),
                "停用的送出鈕與停用的 ＋ 是同一個樣式")
        let attach = try #require(composer.declaration("struct", "ComposerCircleButtonBody"))
        #expect(attach.contains(".controlFill(isEnabled ? .surfaceField : .disabledFill, in: Circle())"))
    }

    @Test("照片記號(白邊、白色符號)對任何照片 ≥ 3:1:中性深底疊在白照片上算")
    func photoMarkStandsOut() {
        let white = ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF)
        for appearance in PaletteTests.Appearance.allCases {
            let fill = PaletteTests.composite(
                appearance.value(of: WhiteTextFill.photoMark.token.values), over: white, alpha: WhiteTextFill.photoMarkOpacity)
            #expect(white.contrastRatio(with: fill) >= 3, "\(appearance) \(fill)")
        }
    }

    @Test("主色 tint 的四種外觀等於 Asset Catalog 的 AccentColor")
    func accentTintEqualsAsset() throws {
        let asset = try AccentColorTests.accentColorAsset()
        for appearance in PaletteTests.Appearance.allCases {
            let token = AccentTintStyle.token(
                isDark: appearance == .dark || appearance == .darkHighContrast, highContrast: appearance.isHighContrast)
            #expect(appearance.value(of: token.values) == appearance.value(of: asset), "\(appearance) \(token.rawValue)")
        }
    }
}
