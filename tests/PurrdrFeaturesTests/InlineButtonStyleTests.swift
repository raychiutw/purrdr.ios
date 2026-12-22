import Foundation
import PurrdrCore
import SwiftUI
@testable import PurrdrFeatures
import Testing

/// 共用頁內按鈕修飾的規格(#849、spec #862、#863):實心與文字兩種樣式,只用 iOS 內建按鈕樣式。
@Suite("頁內按鈕樣式")
struct InlineButtonStyleTests {
    /// `src/PurrdrFeatures` 的原始碼全文(要比對字面先後順序時用;一般守門用 `SourceScan`)。
    private static func rawSource(_ name: String) throws -> String {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "src/PurrdrFeatures")
        return try String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }

    @Test("標準 50pt、最小寬 200pt;小型約 34pt、不設最小寬")
    func sizes() {
        #expect(InlineButtonSize.standard.height == 50)
        #expect(InlineButtonSize.standard.minWidth == 200)
        #expect(InlineButtonSize.compact.height == 34)
        #expect(InlineButtonSize.compact.minWidth == 0)
    }

    @Test("兩種尺寸的可點範圍都 ≥ 44pt")
    func hitTargetIsAtLeast44() {
        #expect(InlineButtonSize.standard.hitTarget >= 44)
        #expect(InlineButtonSize.compact.hitTarget >= 44)
    }

    @Test("小型按鈕外觀不變,可點範圍向外擴到 44pt;標準尺寸不擴")
    func compactHitAreaIsOutset() {
        #expect(InlineButtonSize.compact.height == 34)
        #expect(InlineButtonSize.compact.height + 2 * InlineButtonSize.compact.hitOutset >= 44)
        #expect(InlineButtonSize.standard.hitOutset == 0)
    }

    @Test("並列的實心與文字按鈕間距 12pt;文字按鈕與無邊框元件至少 24pt")
    func spacingConstants() {
        #expect(InlineButtonSpacing.betweenButtons == 12)
        #expect(InlineButtonSpacing.textToPlain >= 24)
    }

    @Test("小型按鈕可點範圍至少 44×44pt(frame 最小寬高包在 contentShape 之內)")
    func compactHitAreaHasMinimumSize() throws {
        #expect(InlineButtonSize.compact.hitTarget >= 44)
        let source = try Self.rawSource("InlineButtonStyle.swift")
        let frame = try #require(source.range(of: "frame(minWidth: size.hitTarget, minHeight: size.hitTarget)"))
        let shape = try #require(source.range(of: ".contentShape(.interaction, Rectangle())"))
        #expect(frame.lowerBound < shape.lowerBound)
    }

    @Test("拖放提示不用主色(不能點的元素)")
    func dropHintIsNotTinted() throws {
        let source = try Self.rawSource("ComposerView.swift")
        let hint = try #require(source.range(of: "Drop to Attach"))
        let line = source[hint.lowerBound...].prefix { $0 != "\n" }
        #expect(!line.contains(".tint"))
    }

    @Test("共用修飾用 contentShape 擴大可點範圍")
    func modifierExpandsHitShape() throws {
        let file = try SourceScan.file("InlineButtonStyle.swift")
        #expect(file.contains(".contentShape(.interaction"), "小型按鈕要用 .contentShape(.interaction, …) 擴大可點範圍")
        #expect(file.contains("hitOutset"))
    }

    @Test("四種樣式都有:主要、次要、破壞性、破壞性次要")
    func kinds() {
        #expect(InlineButtonKind.allCases == [.primary, .secondary, .destructive, .destructiveSecondary])
    }

    @Test("實心只有主要與破壞性;次要與破壞性次要沒有底色")
    func onlyPrimaryAndDestructiveHaveFill() {
        #expect(InlineButtonKind.primary.hasFill)
        #expect(InlineButtonKind.destructive.hasFill)
        #expect(!InlineButtonKind.secondary.hasFill)
        #expect(!InlineButtonKind.destructiveSecondary.hasFill)
    }

    @Test("破壞性樣式帶 destructive role,其餘沒有")
    func destructiveKindsCarryDestructiveRole() {
        #expect(InlineButtonKind.destructive.role == .destructive)
        #expect(InlineButtonKind.destructiveSecondary.role == .destructive)
        #expect(InlineButtonKind.primary.role == nil)
        #expect(InlineButtonKind.secondary.role == nil)
    }

    @Test("文字按鈕用系統 .borderless,實心用系統 .borderedProminent 膠囊,不自訂外觀、不用 Liquid Glass")
    func implementationUsesSystemStylesOnly() throws {
        let file = try SourceScan.file("InlineButtonStyle.swift")
        #expect(file.contains("buttonStyle(.borderless)"))
        #expect(file.contains("solidCapsuleButton("), "實心走共用的系統膠囊修飾")
        #expect(file.contains("AnyShapeStyle(.prominentFill)") && file.contains("AnyShapeStyle(.onProminentFill)"),
                "綠色實心鈕的底與字是色票的一對")
        let solid = try SourceScan.file("FilledProminentButtonStyle.swift")
        #expect(solid.contains("buttonStyle(.borderedProminent).buttonBorderShape(.capsule)"))
        #expect(!file.contains(".glass"))
        #expect(!file.contains("glassProminent"))
        #expect(!file.contains(": ButtonStyle"), "不自訂按鈕樣式(按下效果與按鈕形狀交給系統)")
        #expect(!file.contains("Capsule()"), "不自畫膠囊底")
        #expect(!file.contains("configuration.isPressed"), "不自訂按下效果")
    }

    @Test("淡底已移除:不再有淡底不透明度與淡底專用文字色")
    func softFillIsGone() throws {
        let file = try SourceScan.file("InlineButtonStyle.swift")
        #expect(!file.contains("InlineButtonFill"))
        #expect(!file.contains("softAccentOpacity"))
        #expect(!file.contains("softDestructiveOpacity"))
        #expect(!file.contains("secondaryButtonText"))
        #expect(!file.contains("destructiveButtonSoftText"))
        #expect(!file.contains("SoftAccentFillStyle"))
    }

    @Test("小型用 .controlSize 搭 .subheadline 字型")
    func compactUsesSystemControlSizeAndSubheadline() throws {
        let file = try SourceScan.file("InlineButtonStyle.swift")
        #expect(file.contains(".subheadline"))
        #expect(file.contains(".controlSize("))
    }
}

/// 文字按鈕的字色(spec #862)。
@Suite("頁內按鈕字色")
struct InlineButtonTextColorTests {
    static let darkPageAndCards = [
        ThemeColor(red: 0x00, green: 0x00, blue: 0x00), ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E),
        ThemeColor(red: 0x2C, green: 0x2C, blue: 0x2E), ThemeColor(red: 0x3A, green: 0x3A, blue: 0x3C),
    ]
    static let lightPageAndCards = [
        ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF), ThemeColor(red: 0xF2, green: 0xF2, blue: 0xF7),
        ThemeColor(red: 0xEF, green: 0xEF, blue: 0xF0),
    ]

    @Test("次要用預設主色、警告用預設紅色")
    func defaultColors() {
        #expect(InlineButtonAppearance.textColor(kind: .secondary, isDark: false, highContrast: false)
            == AccessibleColors.inlineButtonText.light)
        #expect(InlineButtonAppearance.textColor(kind: .destructiveSecondary, isDark: true, highContrast: true)
            == AccessibleColors.destructiveButtonText.darkHighContrast)
    }

    @Test("實心沒有文字色(字色由實心規則決定)")
    func solidHasNoTextColor() {
        #expect(InlineButtonAppearance.textColor(kind: .primary, isDark: false, highContrast: false) == nil)
        #expect(InlineButtonAppearance.textColor(kind: .destructive, isDark: true, highContrast: false) == nil)
    }

    @Test("文字按鈕字色 ≥ 4.5:1(含增加對比;主色淺色一般外觀是知情取捨,不檢查)")
    func textColorsAreReadableOnAllBackgrounds() {
        let accent = AccessibleColors.inlineButtonText
        let red = AccessibleColors.destructiveButtonText
        let cases: [(String, ThemeColor, [ThemeColor])] = [
            // 主色淺色是 app icon 綠,對白底約 2.5:1:知情取捨(#1416),只檢查它的深色與增加對比。
            ("主色深色", accent.dark, Self.darkPageAndCards),
            ("主色淺色高對比", accent.lightHighContrast, AccessibleColorsTests.lightHighContrastBackgrounds),
            ("主色深色高對比", accent.darkHighContrast, AccessibleColorsTests.darkHighContrastBackgrounds),
            ("紅淺色", red.light, Self.lightPageAndCards),
            ("紅深色", red.dark, Self.darkPageAndCards),
            ("紅淺色高對比", red.lightHighContrast, AccessibleColorsTests.lightHighContrastBackgrounds),
            ("紅深色高對比", red.darkHighContrast, AccessibleColorsTests.darkHighContrastBackgrounds),
        ]
        for (name, color, backgrounds) in cases {
            for background in backgrounds {
                let ratio = color.contrastRatio(with: background)
                #expect(ratio >= 4.5, "\(name) \(color) 對 \(background) 只有 \(ratio)")
            }
        }
    }

    @Test("增加對比的新值:主色文字取自 AccentColor;紅淺色 #9C0010、深色 #FFB4AE,且都不同於一般值")
    func highContrastValuesDifferFromNormal() {
        let accent = AccessibleColors.inlineButtonText
        let red = AccessibleColors.destructiveButtonText
        #expect(accent.lightHighContrast == AccessibleColors.accent.lightHighContrast)
        #expect(accent.darkHighContrast == AccessibleColors.accent.darkHighContrast)
        #expect(red.lightHighContrast == ThemeColor(red: 0x9C, green: 0x00, blue: 0x10))
        #expect(red.darkHighContrast == ThemeColor(red: 0xFF, green: 0xB4, blue: 0xAE))
        for palette in [accent, red, AccessibleColors.destructiveButtonFill] {
            #expect(palette.light != palette.lightHighContrast)
            #expect(palette.dark != palette.darkHighContrast)
        }
    }
}
