import Foundation
@testable import PurrdrDesign

/// 設計資料(`docs/design/tokens.json`、`tokens.css`)由色票表格產生(#1595),比照 `NOTICE` 的做法:
/// 不手改,改表格後跑 `UPDATE_PALETTE=1 swift test --filter DesignExportTests` 重產。
enum DesignExport {
    static let regenerate = "UPDATE_PALETTE=1 swift test --filter DesignExportTests"

    /// (主題代號, 名稱, 取哪個值)
    static let themes: [(id: String, name: String, value: @Sendable (Shade) -> RGB)] = [
        ("light", "淺色", { $0.light }),
        ("dark", "深色", { $0.dark }),
        ("light-high-contrast", "淺色增加對比", { $0.lightHighContrast }),
        ("dark-high-contrast", "深色增加對比", { $0.darkHighContrast }),
    ]

    static func opacity(_ opacity: Opacity, theme: String) -> Double {
        switch theme {
        case "light": opacity.light
        case "dark": opacity.dark
        case "light-high-contrast": opacity.lightHighContrast
        default: opacity.darkHighContrast
        }
    }

    static func role(_ role: ColorRole) -> String {
        switch role {
        case .surface: "surface"
        case .decorative: "decorative"
        case .text: "text"
        case .graphic: "graphic"
        case .whiteTextFill: "white-text-fill"
        }
    }

    /// 值沿用別的 token 的那一筆(別名,或另疊不透明度)。
    static func referenced(_ spec: TokenSpec) -> Token? {
        switch spec.source {
        case .alias(let target), .faded(let target, _): target
        default: nil
        }
    }

    // MARK: JSON

    static func entry(_ token: Token) -> [String: Any] {
        let spec = token.spec
        var values: [String: Any] = [:]
        var elevated: [String: Any] = [:]
        for theme in themes {
            if let target = referenced(spec) {
                values[theme.id] = "{\(target.rawValue)}"
            } else {
                values[theme.id] = theme.value(token.shade).hex
            }
        }
        for theme in themes where theme.value(token.elevatedShade) != theme.value(token.shade) {
            elevated[theme.id] = theme.value(token.elevatedShade).hex
        }
        var result: [String: Any] = [
            "name": token.rawValue, "value": values, "role": role(spec.role), "usage": spec.usage,
        ]
        if !elevated.isEmpty { result["elevated"] = elevated }
        if !spec.on.isEmpty { result["on"] = spec.on.map(\.rawValue) }
        if !spec.over.isEmpty { result["over"] = spec.over.map(\.rawValue) }
        if let standsOut = spec.standsOut {
            result["standsOut"] = [
                "from": standsOut.from.map(\.rawValue), "minimum": NSDecimalNumber(string: "\(standsOut.minimum)"),
            ] as [String: Any]
        }
        switch spec.source {
        case .system(let color, _, _, _): result["system"] = "\(color)"
        case .systemInDark(let color, _, _, _): result["systemInDark"] = "\(color)"
        case .fixed, .alias, .faded: break
        }
        if token.opacity != .opaque {
            result["opacity"] = Dictionary(uniqueKeysWithValues: themes.map {
                ($0.id, NSDecimalNumber(string: "\(opacity(token.opacity, theme: $0.id))"))
            })
        }
        return result
    }

    static func json() throws -> String {
        let root: [String: Any] = [
            "name": "Purrdr",
            "_generated": "只含顏色(沒有字級、間距、圓角,不要拿來覆蓋設計端含那些欄位的檔案)。由 src/PurrdrDesign/TokenTable.swift 產生,不要手改;重產:\(regenerate)。system／systemInDark 的值是系統色的約值。",
            "color": [
                "themes": themes.map { ["id": $0.id, "name": $0.name] },
                "tokens": Token.allCases.map(entry),
            ] as [String: Any],
        ]
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    // MARK: CSS

    static func declaration(_ token: Token, theme: Int, elevated: Bool = false) -> String {
        if case .alias(let target) = token.spec.source { return "  --\(token.rawValue): var(--\(target.rawValue));" }
        let value = themes[theme].value(elevated ? token.elevatedShade : token.shade)
        let alpha = opacity(token.opacity, theme: themes[theme].id)
        let text = alpha == 1 ? value.hex : "rgba(\(value.red), \(value.green), \(value.blue), \(alpha))"
        return "  --\(token.rawValue): \(text);"
    }

    static func block(_ selector: String, _ tokens: [Token], theme: Int, elevated: Bool = false) -> String {
        "\(selector) {\n" + tokens.map { declaration($0, theme: theme, elevated: elevated) }.joined(separator: "\n") + "\n}"
    }

    /// 兩個主題(`base`、`other`)有任一個值不同;別名一律列出(在同一個元素上重新解析)。
    static func differs(_ token: Token, _ base: Int, _ other: Int) -> Bool {
        themes[base].value(token.shade) != themes[other].value(token.shade)
            || opacity(token.opacity, theme: themes[base].id) != opacity(token.opacity, theme: themes[other].id)
    }

    static func css() -> String {
        let all = Array(Token.allCases)
        let light = #":root, [data-theme="light"]"#
        let dark = #"[data-theme="dark"]"#
        // 淺色的高對比規則含 `:root`,深色根元素也會中,所以深色要把淺色改過的一併蓋回。
        let lightHigh = all.filter { differs($0, 0, 2) }
        let darkHigh = all.filter { differs($0, 1, 3) || differs($0, 0, 2) }
        func raised(_ base: Int) -> [Token] {
            all.filter { themes[base].value($0.elevatedShade) != themes[base].value($0.shade) }
        }
        let elevated = #"[data-theme="dark"] [data-level="elevated"]"#
        return """
        /* 只含顏色(沒有字級、間距、圓角,不要拿來覆蓋設計端含那些欄位的檔案)。由 src/PurrdrDesign/TokenTable.swift 產生,不要手改;重產:\(regenerate)。系統色是約值。 */
        \(block(light, all, theme: 0))
        \(block(dark, all, theme: 1))
        /* 增加對比 */
        @media (prefers-contrast: more) {
        \(block(light, lightHigh, theme: 2))
        \(block(dark, darkHigh, theme: 3))
        }
        /* 深色 sheet(elevated) */
        \(block(elevated, raised(1), theme: 1, elevated: true))
        @media (prefers-contrast: more) {
        \(block(elevated, raised(3), theme: 3, elevated: true))
        }

        """
    }
}
