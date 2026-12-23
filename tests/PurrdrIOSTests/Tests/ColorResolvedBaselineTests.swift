#if os(iOS)
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrDesign
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 色票搬移的遷移守門(#1594):每個顏色在 8 種外觀(深淺 × 增加對比 × 一般／elevated)解析出來的 RGBA,
/// 由搬移**前**的程式寫進 `tests/ColorBaseline/resolved.json`,搬移後必須逐字相同(含系統色與 alpha)。#1597 移除。
/// 重產:`TEST_RUNNER_UPDATE_COLOR_BASELINE=1 xcodebuild test …`。
@MainActor @Suite("解析後色值基準檔")
struct ColorResolvedBaselineTests {
    static let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "ColorBaseline/resolved.json")

    static func colors() -> [String: UIColor] {
        var result: [String: UIColor] = [:]
        // 色票清單的 34 個(含底色;畫面的 `PaletteToken` 只剩前景與控制項填色,#1596),和 `Token.paletteCases` 同一段。
        for token in Token.allCases.prefix(34) { result["palette.\(token.rawValue)"] = TransitionPalette.color(token.rawValue).uiColor }
        for kind in CodeSyntaxPalette.allKinds { result["syntax.\(kind)"] = UIColor(CodeSyntaxPalette.color(for: kind)) }
        result["secondaryText"] = UIColor(Color.secondaryText)
        result["destructiveText"] = UIColor(Color.destructiveText)
        result["onAccent"] = UIColor(Color.onAccent)
        result["brandSolid"] = UIColor(Color.brandSolid)
        result["selectionTint"] = UIColor.selectionTint
        result["accentTint"] = AccessibleColors.accent.uiColor
        result["dataUsageWifi"] = AccessibleColors.dataUsageWifi.uiColor
        result["dataUsageCellular"] = UIColor(Color.dataUsageCellular)
        result["usageTrack"] = UIColor(AccessibleColors.usageTrack)
        result["planUsage.ample"] = AccessibleColors.planUsage(.ample).uiColor
        result["planUsage.low"] = AccessibleColors.planUsage(.low).uiColor
        result["planUsage.depleted"] = AccessibleColors.planUsage(.depleted).uiColor
        for (index, fill) in WhiteTextFill.all.enumerated() { result["whiteTextFill.\(index)"] = UIColor(fill.color) }
        return result
    }

    static func current() throws -> String {
        var all: [String: [String: String]] = [:]
        for (name, color) in colors() {
            var entry: [String: String] = [:]
            for style in [UIUserInterfaceStyle.light, .dark] {
                for contrast in [UIAccessibilityContrast.normal, .high] {
                    for level in [UIUserInterfaceLevel.base, .elevated] {
                        let traits = UITraitCollection { traits in
                            traits.userInterfaceStyle = style
                            traits.accessibilityContrast = contrast
                            traits.userInterfaceLevel = level
                        }
                        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                        #expect(color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha), "\(name)")
                        let key = "\(style == .dark ? "dark" : "light").\(contrast == .high ? "high" : "normal").\(level == .elevated ? "elevated" : "base")"
                        entry[key] = [red, green, blue, alpha].map { String(Int(($0 * 255).rounded())) }.joined(separator: " ")
                    }
                }
            }
            all[name] = entry
        }
        let data = try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    @Test("8 種外觀解析出的 RGBA 與搬移前逐字相同")
    func resolvedColorsMatchBaseline() throws {
        let current = try Self.current()
        if ProcessInfo.processInfo.environment["UPDATE_COLOR_BASELINE"] == "1" {
            try current.write(to: Self.file, atomically: true, encoding: .utf8)
        }
        let expected = try String(contentsOf: Self.file, encoding: .utf8)
        #expect(current == expected, "解析後色值與基準檔不同")
    }
}
#endif
