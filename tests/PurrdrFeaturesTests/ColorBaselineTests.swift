import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import PurrdrNotificationContent
import Testing
@testable import PurrdrDesign
@testable import PurrdrFeatures

/// 色票搬移的遷移守門(#1594):色值基準檔 `tests/ColorBaseline/values.json` 由搬移**前**的程式產生,搬移後必須逐字相同。
/// #1597 連同基準檔移除。重產(只在有意改色時):`UPDATE_COLOR_BASELINE=1 swift test --filter ColorBaselineTests`。
@Suite("色值基準檔")
struct ColorBaselineTests {
    static let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "ColorBaseline/values.json")

    static func hex(_ color: ThemeColor) -> String { String(format: "#%02X%02X%02X", color.red, color.green, color.blue) }

    /// 基準檔裡系統色的寫法(UIKit 的名稱)。
    static func name(_ color: SystemColor) -> String {
        switch color {
        case .orange: "systemOrange"
        case .green: "systemGreen"
        case .tertiaryFill: "tertiarySystemFill"
        default: "\(color)"
        }
    }

    static func systemName(_ token: String, inDark: Bool = false) -> String {
        let color = TransitionPalette.color(token)
        return (inDark ? color.systemInDark : color.system).map(name) ?? "無"
    }

    static func quad(_ palette: ContrastPalette) -> [String: Any] {
        var result: [String: Any] = [
            "light": hex(palette.light), "dark": hex(palette.dark),
            "lightHighContrast": hex(palette.lightHighContrast), "darkHighContrast": hex(palette.darkHighContrast),
        ]
        if let color = palette.systemInDark { result["systemInDark"] = name(color) }
        return result
    }

    static func current() -> [String: Any] {
        var palette: [String: Any] = [:]
        for token in Token.paletteCases {
            var entry: [String: Any] = [
                "role": "\(token.role)", "backgrounds": token.backgrounds.map(\.rawValue),
                "underlays": token.underlays.tokens.map(\.rawValue), "underlayMinimum": "\(token.underlays.minimum)",
                "base": quad(token.values), "elevated": quad(token.elevatedValues),
            ]
            if let color = TransitionPalette.color(token.rawValue).system { entry["system"] = name(color) }
            palette[token.rawValue] = entry
        }
        var syntax: [String: Any] = [:]
        for kind in CodeSyntaxPalette.allKinds { syntax["\(kind)"] = quad(CodeSyntaxPalette.palette(for: kind)) }
        var widgetAvatar: [String: Any] = [:]
        for code in ["claude", "codex", "gemini", "opencode", "copilot", "agy", "unknown"] {
            let style = AgentAvatarStyle.style(forAgent: code)
            let shade = TransitionPalette.color("widget-avatar-\(style.paletteSlot)").shade!
            widgetAvatar[code] = [
                "normal": hex(ThemeColor(shade.light)), "highContrast": hex(ThemeColor(shade.lightHighContrast)), "slot": style.paletteSlot,
            ]
        }
        return [
            "palette": palette,
            "syntax": syntax,
            "widgetAvatar": widgetAvatar,
            "secondaryText": [
                "light": hex(AccessibleColors.secondaryTextLight.normal),
                "lightHighContrast": hex(AccessibleColors.secondaryTextLight.highContrast),
                "systemInDark": systemName("secondary-text", inDark: true),
            ],
            "accentTint": quad(AccessibleColors.accent),
            "onAccent": quad(AccessibleColors.onAccent),
            "destructiveText": quad(AccessibleColors.destructiveText),
            "dataUsageWifi": quad(AccessibleColors.dataUsageWifi),
            "dataUsageCellular": ["system": systemName("data-usage-cellular")],
            "usageTrack": ["system": systemName("usage-track")],
            "planUsage": [
                "ample": quad(AccessibleColors.planUsage(.ample)), "low": quad(AccessibleColors.planUsage(.low)),
                "depleted": quad(AccessibleColors.planUsage(.depleted)),
            ],
            "pushIconHex": PushHostIconColor.accent,
            "whiteTextFill": WhiteTextFill.all.map(\.token.rawValue),
        ]
    }

    static func encoded(_ value: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    @Test("每個色值與搬移前逐字相同")
    func valuesMatchBaseline() throws {
        let current = try Self.encoded(Self.current())
        if ProcessInfo.processInfo.environment["UPDATE_COLOR_BASELINE"] == "1" {
            try current.write(to: Self.file, atomically: true, encoding: .utf8)
        }
        let expected = try String(contentsOf: Self.file, encoding: .utf8)
        #expect(current == expected, "色值與基準檔不同:\n\(Self.differences(expected, current))")
    }

    static func differences(_ expected: String, _ current: String) -> String {
        let old = expected.split(separator: "\n", omittingEmptySubsequences: false)
        let new = current.split(separator: "\n", omittingEmptySubsequences: false)
        let changes = new.difference(from: old)
        return changes.prefix(20).map { change in
            switch change {
            case .remove(let offset, let element, _): "- \(offset + 1): \(element)"
            case .insert(let offset, let element, _): "+ \(offset + 1): \(element)"
            }
        }.joined(separator: "\n")
    }
}
