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
        MermaidPalette(tokens: [:])
    }

    /// 換掉底色(讓遮線用的標籤底與所在的泡泡同色)。
    public func replacingBackground(_ background: MermaidRGBA) -> MermaidPalette {
        self
    }

    /// 決定顏色。
    public func resolve(_ color: MermaidColor) -> MermaidRGBA {
        MermaidRGBA(red: 0, green: 0, blue: 0)
    }

    /// 決定填色或筆畫;`nil` 表示不畫。
    public func resolve(_ paint: MermaidPaint) -> MermaidRGBA? {
        nil
    }
}
