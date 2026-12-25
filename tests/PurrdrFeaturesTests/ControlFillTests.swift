import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import SwiftUI
import Testing
@testable import PurrdrDesign

/// 輸入列與控制項的填色(#1561):停用與中性控制是 `disabled-fill`／`surface-field` 底加 `separator` 邊(`disabledControl`)。
@Suite("停用與中性控制填色")
struct ControlFillTests {
    /// 按鈕會放在上面的底:頁面、聊天、清單列、卡片、區塊。
    static let backgrounds: [Token] = [.page, .surfaceChat, .surfaceList, .surfaceCard, .surfaceRaised]

    /// 停用與中性控制的邊線。
    static var border: Token { surfaceStyle(for: .disabledControl, on: .page, in: .page).border! }

    /// 分得出形狀:填色或邊線任一對底 ≥ 1.1(與色票的底色分辨門檻相同)。
    static func standsOut(_ fill: ThemeColor, border: ThemeColor, on background: ThemeColor) -> Bool {
        max(fill.contrastRatio(with: background), border.contrastRatio(with: background)) >= 1.1
    }

    @Test("停用與中性填色在每種底上看得出形狀(四種外觀 × 一般與深色 sheet)", arguments: [Token.disabledFill, .surfaceField])
    func visibleOnSurfaces(fill: Token) {
        for background in Self.backgrounds {
            for (appearance, elevated) in PaletteTests.levels {
                #expect(
                    Self.standsOut(
                        PaletteTests.value(fill, appearance, elevated: elevated),
                        border: PaletteTests.value(Self.border, appearance, elevated: elevated),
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
                for fill in [Token.disabledFill, .surfaceField] {
                    #expect(Self.standsOut(appearance.value(of: fill.values), border: appearance.value(of: Self.border.values), on: glass),
                            "\(fill.rawValue) 在玻璃 \(hex) \(appearance) 分不出來")
                }
            }
        }
    }

    @Test("淺色的停用底是欄位灰")
    func lightDisabledFill() {
        #expect(Token.disabledFill.values.light == Token.surfaceField.values.light)
    }

    @Test("停用樣式(膠囊與圓形)與輸入列圓鈕都經 disabledControl")
    func stylesUseDisabledControl() throws {
        let capsule = try #require(try SourceScan.file("FilledProminentButtonStyle.swift").declaration("struct", "DisabledProminentButtonStyle"))
        #expect(capsule.contains(".disabledControl(Capsule())"))
        #expect(capsule.contains(".foregroundStyle(.palette(.inkSecondary))"))
        let circle = try #require(try SourceScan.file("BrandSolid.swift").declaration("struct", "NeutralDisabledCircleButtonStyle"))
        #expect(circle.contains(".disabledControl(Circle())"))
        let composer = try SourceScan.file("ComposerView.swift")
        #expect(try #require(composer.declaration("struct", "ComposerSendButton")).contains("NeutralDisabledCircleButtonStyle()"),
                "停用的送出鈕與停用的 ＋ 是同一個樣式")
        let attach = try #require(composer.declaration("struct", "ComposerCircleButtonStyle"))
        #expect(attach.contains(".disabledControl(Circle())"))
    }

    @Test("可按的 ＋ 是系統 .bordered(與模型膠囊同款),停用才用 disabledControl,點按範圍 44pt")
    func attachButtonUsesSystemStyle() throws {
        let composer = try SourceScan.file("ComposerView.swift")
        let modifier = try #require(composer.declaration("struct", "ComposerCircleButton"))
        #expect(modifier.contains(".composerSecondaryButtonStyle()"))
        #expect(modifier.contains(".buttonBorderShape(.circle)"))
        #expect(modifier.contains("buttonStyle(ComposerCircleButtonStyle())"), "停用時是 disabledControl 的圓")
        let button = try #require(try SourceScan.file("ComposerImageViews.swift").declaration("struct", "AttachButton"))
        #expect(button.contains(".composerCircleButtonStyle()"))
        #expect(button.contains(".frame(minWidth: 44, minHeight: 44)"))
    }

    @Test("disabledControl 真的畫出邊線:邊緣像素與中心填色不同")
    @MainActor
    func disabledControlDrawsBorder() throws {
        let renderer = ImageRenderer(content: Color.clear.frame(width: 40, height: 40).disabledControl(Rectangle()).appContainer(.chat))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var pixels = [UInt8](repeating: 0, count: 40 * 40 * 4)
        let context = try #require(CGContext(
            data: &pixels, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 40, height: 40))
        func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(pixels[(y * 40 + x) * 4..<(y * 40 + x) * 4 + 3]) }
        #expect(pixel(0, 20) != pixel(20, 20), "沒有邊線:邊緣 \(pixel(0, 20)) 同填色")
    }

    @Test("照片記號(白邊、白色符號)對任何照片 ≥ 3:1:中性深底疊在白照片上算")
    func photoMarkStandsOut() {
        let white = ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF)
        for appearance in PaletteTests.Appearance.allCases {
            let fill = PaletteTests.composite(
                appearance.value(of: Token.photoMark.values), over: white, alpha: Token.photoMark.opacity.light)
            #expect(white.contrastRatio(with: fill) >= 3, "\(appearance) \(fill)")
        }
    }

    @Test("左滑按鈕的填色 tint:一般是綠底 accent,增加對比是 accent-text")
    func fillTint() {
        #expect(AccentFillStyle.token(highContrast: false) == .accent)
        #expect(AccentFillStyle.token(highContrast: true) == .accentText)
    }

    @Test("分頁列選取色:淺色與深色都是 App 綠(深色不跟著綠底加深),增加對比同 accent-text")
    func tabSelectionKeepsAppGreen() {
        let tab = Token.tabSelected.values, appGreen = Token.accent.values.light
        #expect(tab.light == appGreen && tab.dark == appGreen)
        #expect(tab.lightHighContrast == Token.accentText.values.lightHighContrast)
        #expect(tab.darkHighContrast == Token.accentText.values.darkHighContrast)
    }
}
