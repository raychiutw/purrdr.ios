import Foundation

/// 深色或淺色。
public enum MermaidAppearance: Sendable, Equatable {
    case light, dark
}

/// pele 主題色票(`--pele-*`)換成 app 的深淺色(#771)。
public struct MermaidPalette: Sendable, Equatable {
    /// 色票名稱(不含 `--pele-`)對應的顏色。
    public var tokens: [String: MermaidRGBA]

    /// 以色票表建立。
    public init(tokens: [String: MermaidRGBA]) {
        self.tokens = tokens
    }

    /// app 內建的深淺色與增加對比色票。
    public static func standard(appearance: MermaidAppearance, increasedContrast: Bool) -> MermaidPalette {
        // 淺色沿用 pele 預設;深色取 iOS 系統灰階。系列色(series-*)不列，用 pele 的預設值，深淺底都看得清楚。
        switch (appearance, increasedContrast) {
        case (.light, false):
            MermaidPalette(hexTokens: [
                "bg": 0xFFFFFF, "fg": 0x1F1F1F, "muted": 0x6E6E6E, "line": 0x1F1F1F, "surface": 0xF3F3F3,
                "surface-alt": 0xE6E6E6, "border": 0x8A8A8A, "accent": 0x5B7BD5,
            ])
        case (.light, true):
            MermaidPalette(hexTokens: [
                "bg": 0xFFFFFF, "fg": 0x000000, "muted": 0x3A3A3C, "line": 0x000000, "surface": 0xF3F3F3,
                "surface-alt": 0xE6E6E6, "border": 0x3A3A3C, "accent": 0x3355B8,
            ])
        case (.dark, false):
            MermaidPalette(hexTokens: [
                "bg": 0x000000, "fg": 0xF2F2F7, "muted": 0xAEAEB2, "line": 0xE5E5EA, "surface": 0x1C1C1E,
                "surface-alt": 0x2C2C2E, "border": 0x8E8E93, "accent": 0x7D9BEA,
            ])
        case (.dark, true):
            MermaidPalette(hexTokens: [
                "bg": 0x000000, "fg": 0xFFFFFF, "muted": 0xD1D1D6, "line": 0xFFFFFF, "surface": 0x1C1C1E,
                "surface-alt": 0x2C2C2E, "border": 0xC7C7CC, "accent": 0xA3B8F5,
            ])
        }
    }

    private init(hexTokens: [String: UInt32]) {
        self.init(tokens: hexTokens.mapValues { MermaidRGBA(hex: $0) })
    }

    /// 換掉底色(讓遮線用的標籤底與所在的泡泡同色)。
    public func replacingBackground(_ background: MermaidRGBA) -> MermaidPalette {
        var replaced = self
        replaced.tokens["bg"] = background
        return replaced
    }

    /// 決定顏色。
    public func resolve(_ color: MermaidColor) -> MermaidRGBA {
        switch color {
        case .rgba(let rgba):
            return rgba
        case .token(let name, let fallback):
            if let themed = tokens[name] {
                return themed
            }
            if let fallback {
                return resolve(fallback)
            }
            return tokens["fg"] ?? MermaidRGBA(red: 0, green: 0, blue: 0)
        case .mix(let first, let firstWeight, let second):
            let firstColor = resolve(first)
            let secondColor = resolve(second)
            let secondWeight = 1 - firstWeight
            return MermaidRGBA(
                red: firstColor.red * firstWeight + secondColor.red * secondWeight,
                green: firstColor.green * firstWeight + secondColor.green * secondWeight,
                blue: firstColor.blue * firstWeight + secondColor.blue * secondWeight,
                alpha: firstColor.alpha * firstWeight + secondColor.alpha * secondWeight
            )
        }
    }

    /// 決定填色或筆畫;`nil` 表示不畫。
    public func resolve(_ paint: MermaidPaint) -> MermaidRGBA? {
        guard case .color(let color, let opacity) = paint else { return nil }
        var rgba = resolve(color)
        rgba.alpha *= opacity
        return rgba
    }
}
