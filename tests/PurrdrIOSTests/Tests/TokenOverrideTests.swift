#if os(iOS)
import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI
import Testing
import UIKit
@testable import PurrdrDesign
@testable import PurrdrFeatures

/// 改表格必須生效(#1594):把一個 token 換成假的固定值,畫面取這個顏色的入口在 8 種外觀解析出的值都要跟著變。
/// 涵蓋所有 token(含來源是系統色、深色才用系統色、別名的)。
@MainActor @Suite("改表格一定生效")
struct TokenOverrideTests {
    /// token → 畫面取色的入口。小工具頭像在 extension 裡,走的就是 `PurrdrDesign` 的解析入口。
    static func accessors() -> [Token: [() -> UIColor]] {
        var result: [Token: [() -> UIColor]] = [:]
        // `PurrdrDesign` 的元件與規則取色的入口:每個 token 都有,新 token 自動涵蓋。
        for token in Token.allCases {
            result[token] = [{ token.uiColor }, { UIColor(token.color) }]
        }
        for token in PaletteToken.allCases {
            result[Token(rawValue: token.rawValue)!, default: []] += [{ token.uiColor }, { UIColor(token.color) }]
        }
        // 公開給畫面的 UIKit／`Color` 入口。不透明度另外比,這裡只看色值跟不跟表格。
        for mark in SurfaceMark.allCases {
            result[mark.token, default: []] += [
                { UIColor.app(mark).withAlphaComponent(1) }, { UIColor(Color.surfaceMark(mark)).withAlphaComponent(1) },
            ]
        }
        for flag in [false, true] {
            result[inlineCodeToken(inBubble: flag), default: []].append({ UIColor.appInlineCode(inBubble: flag) })
            result[flag ? .bubbleUser : .bubbleAgent, default: []].append({ UIColor.appBubble(user: flag) })
        }
        for kind in CodeSyntaxPalette.allKinds {
            let name = kind == .builtIn ? "syntax-built-in" : "syntax-\(kind)"
            result[Token(rawValue: name)!, default: []] += [{ UIColor(CodeSyntaxPalette.color(for: kind)) }]
        }
        result[.secondaryText, default: []] += [{ UIColor(Color.secondaryText) }]
        result[.destructiveText, default: []] += [{ UIColor(Color.destructiveText) }]
        result[.accentTint, default: []] += [{ AccessibleColors.accent.uiColor }]
        result[.brandSolid, default: []] += [{ UIColor(Color.brandSolid) }]
        result[.dataUsageWifi, default: []] += [{ AccessibleColors.dataUsageWifi.uiColor }, { UIColor(AccessibleColors.dataUsageWifi.color) }]
        result[.dataUsageCellular, default: []] += [{ UIColor(Color.dataUsageCellular) }]
        result[.usageTrack, default: []] += [{ UIColor(AccessibleColors.usageTrack) }]
        for token in Token.allCases where token.rawValue.hasPrefix("widget-avatar-") {
            result[token, default: []] += [{ TransitionPalette.color(token.rawValue).uiColor }]
        }
        return result
    }

    /// 清單按下的列是「分隔線疊在列底上」的合成色,不是單一 token:列底或分隔線一改,結果就要跟著變。
    @Test("按下的列跟著列底與分隔線的表格值走", arguments: [Token.surfaceList, .surfaceField])
    func pressedRowFollowsTheRowFill(row: Token) {
        let traits = UITraitCollection(userInterfaceStyle: .light)
        func pressed() -> String { Self.rgb(UIColor.pressedRow(over: row.uiColor).resolvedColor(with: traits)) }
        let before = pressed()
        var spec = row.tableSpec
        spec.source = .fixed(Self.fake)
        spec.elevated = nil
        TokenOverride.$specs.withValue([row: spec]) {
            #expect(pressed() != before)
            #expect(pressed().hasSuffix(" 255"), "按下的列要不透明")
        }
    }

    static var fake: Shade { Shade(0x010203, 0x040506, 0x070809, 0x0A0B0C) }

    @Test("每個 token 都有入口")
    func everyTokenHasAnAccessor() {
        let missing = Token.allCases.filter { Self.accessors()[$0] == nil }
        #expect(missing.isEmpty, "\(missing.map(\.rawValue))")
    }

    @Test("換掉表格的值,每個入口在 8 種外觀都跟著變")
    func overridingTheTableChangesEveryAccessor() {
        var ignored: [String] = []
        for token in Token.allCases {
            var spec = token.tableSpec
            spec.source = .fixed(Self.fake)
            spec.elevated = nil
            TokenOverride.$specs.withValue([token: spec]) {
                for (index, accessor) in (Self.accessors()[token] ?? []).enumerated() {
                    let color = accessor()
                    for dark in [false, true] {
                        for high in [false, true] {
                            for elevated in [false, true] {
                                let traits = UITraitCollection { traits in
                                    traits.userInterfaceStyle = dark ? .dark : .light
                                    traits.accessibilityContrast = high ? .high : .normal
                                    traits.userInterfaceLevel = elevated ? .elevated : .base
                                }
                                let shade = Self.fake
                                let expected = dark ? (high ? shade.darkHighContrast : shade.dark) : (high ? shade.lightHighContrast : shade.light)
                                let want = "\(expected.red) \(expected.green) \(expected.blue) 255"
                                let got = Self.rgb(color.resolvedColor(with: traits))
                                if got != want {
                                    ignored.append("\(token.rawValue)#\(index) \(dark ? "dark" : "light") \(high ? "high" : "normal") \(elevated ? "elevated" : "base"): \(got)")
                                }
                            }
                        }
                    }
                }
            }
        }
        #expect(ignored.isEmpty, "表格改了卻沒生效:\n\(ignored.joined(separator: "\n"))")
    }

    static func rgb(_ color: UIColor) -> String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha].map { String(Int(($0 * 255).rounded())) }.joined(separator: " ")
    }
}
#endif
