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
        #expect(file.contains(".palette(.accent)") && file.contains(".palette(.onAccent)"), "綠色實心鈕的底與字是色票的一對")
        #expect(file.contains("InlineButtonAppearance.destructiveFill.textColor"), "紅色實心鈕的白字只經 WhiteTextFill")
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

/// 文字按鈕的字色(spec #862、#1561):讀色票。
@Suite("頁內按鈕字色")
struct InlineButtonTextColorTests {
    /// 文字按鈕會放在上面的底(#1561 留言:清單列灰上 App 綠只有約 1.9:1)。
    static let backgrounds: [PaletteToken] = [.surfaceList, .surfaceChat, .page]

    @Test("次要用 accent-text、警告用 destructive;實心沒有文字色")
    func textTokens() {
        #expect(InlineButtonAppearance.textToken(kind: .secondary) == .accentText)
        #expect(InlineButtonAppearance.textToken(kind: .destructiveSecondary) == .destructive)
        #expect(InlineButtonAppearance.textToken(kind: .primary) == nil)
        #expect(InlineButtonAppearance.textToken(kind: .destructive) == nil)
    }

    @Test("文字按鈕字色在清單列、聊天與頁面底 ≥ 4.5:1,增加對比 ≥ 7:1(含深色 sheet)",
          arguments: [InlineButtonKind.secondary, .destructiveSecondary])
    func readable(kind: InlineButtonKind) throws {
        let token = try #require(InlineButtonAppearance.textToken(kind: kind))
        for background in Self.backgrounds {
            for (appearance, elevated) in PaletteTests.levels {
                let ratio = PaletteTests.value(token, appearance, elevated: elevated)
                    .contrastRatio(with: PaletteTests.value(background, appearance, elevated: elevated))
                #expect(ratio >= (appearance.isHighContrast ? 7 : 4.5),
                        "\(token.rawValue) 對 \(background.rawValue) \(appearance) elevated=\(elevated) 只有 \(ratio)")
            }
        }
    }

    @Test("文字按鈕與底部次要按鈕的 tint 走色票")
    func wiring() throws {
        let file = try SourceScan.file("InlineButtonStyle.swift")
        #expect(file.contains("InlineButtonAppearance.textToken(kind: kind)"))
        #expect(file.contains(".tint(.palette(.accentText))"), "底部次要按鈕的字也是 accent-text")
    }
}
