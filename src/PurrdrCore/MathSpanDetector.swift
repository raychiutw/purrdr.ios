import Foundation

/// 文字裡的一段數學式(#770)。範圍以 UTF-16 計(對應 `NSRange`),含分隔符號。
public struct MathSpan: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case inline
        case display
    }

    public var range: Range<Int>
    /// 去掉分隔符號與頭尾空白的 LaTeX。
    public var latex: String
    public var kind: Kind

    public init(range: Range<Int>, latex: String, kind: Kind) {
        self.range = range
        self.latex = latex
        self.kind = kind
    }
}

/// 找出行內與區塊數學式(`$…$`、`$$…$$`、`\(…\)`、`\[…\]`)。
public enum MathSpanDetector {
    public static func spans(in text: String) -> [MathSpan] {
        []
    }
}
