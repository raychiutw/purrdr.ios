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
    private static func unit(_ character: Unicode.Scalar) -> UInt16 { UInt16(character.value) }
    private static let dollar = unit("$")
    private static let backslash = unit("\\")
    private static let backtick = unit("`")
    private static let tilde = unit("~")
    private static let newline = unit("\n")

    /// 依序回傳數學式;程式碼(圍欄與行內)與跳脫的 `\$` 不算。
    public static func spans(in text: String) -> [MathSpan] {
        let units = Array(text.utf16)
        var found: [MathSpan] = []
        var index = 0
        while index < units.count {
            if isLineStart(units, index), let fenceEnd = fencedCodeEnd(units, from: index) {
                index = fenceEnd
                continue
            }
            switch units[index] {
            case backtick:
                index = skipCodeSpan(units, from: index)
            case backslash:
                if let span = bracketSpan(units, at: index) {
                    found.append(span)
                    index = span.range.upperBound
                } else {
                    index += 2
                }
            case dollar:
                if let span = dollarSpan(units, at: index) {
                    found.append(span)
                    index = span.range.upperBound
                } else {
                    index += units.indices.contains(index + 1) && units[index + 1] == dollar ? 2 : 1
                }
            default:
                index += 1
            }
        }
        return found
    }

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D
    }

    private static func isDigit(_ unit: UInt16) -> Bool {
        unit >= 0x30 && unit <= 0x39
    }

    private static func isLineStart(_ units: [UInt16], _ index: Int) -> Bool {
        index == 0 || units[index - 1] == newline
    }

    private static func lineEnd(_ units: [UInt16], from index: Int) -> Int {
        var end = index
        while end < units.count, units[end] != newline { end += 1 }
        return end
    }

    /// 圍欄標記:至多 3 個空白縮排後連續 3 個以上的 ``` 或 ~~~。
    private static func fenceMarker(_ units: [UInt16], lineStart: Int) -> (unit: UInt16, count: Int)? {
        var cursor = lineStart
        while cursor < units.count, units[cursor] == 0x20, cursor - lineStart < 3 { cursor += 1 }
        guard cursor < units.count, units[cursor] == backtick || units[cursor] == tilde else { return nil }
        let unit = units[cursor]
        var count = 0
        while cursor + count < units.count, units[cursor + count] == unit { count += 1 }
        return count >= 3 ? (unit, count) : nil
    }

    /// 圍欄程式碼的結尾位置(含結尾圍欄那行);沒有結尾圍欄就吃到文字尾。
    private static func fencedCodeEnd(_ units: [UInt16], from lineStart: Int) -> Int? {
        guard let opening = fenceMarker(units, lineStart: lineStart) else { return nil }
        var cursor = lineEnd(units, from: lineStart)
        while cursor < units.count {
            let nextLine = cursor + 1
            if nextLine >= units.count { return units.count }
            if let closing = fenceMarker(units, lineStart: nextLine), closing.unit == opening.unit,
               closing.count >= opening.count {
                return min(lineEnd(units, from: nextLine) + 1, units.count)
            }
            cursor = lineEnd(units, from: nextLine)
        }
        return units.count
    }

    /// 行內程式碼:同長度的反引號配對;沒有配對就只跳過這一串反引號。
    private static func skipCodeSpan(_ units: [UInt16], from index: Int) -> Int {
        var openLength = 0
        while index + openLength < units.count, units[index + openLength] == backtick { openLength += 1 }
        var cursor = index + openLength
        while cursor < units.count {
            guard units[cursor] == backtick else {
                cursor += 1
                continue
            }
            var runLength = 0
            while cursor + runLength < units.count, units[cursor + runLength] == backtick { runLength += 1 }
            if runLength == openLength { return cursor + runLength }
            cursor += runLength
        }
        return index + openLength
    }

    /// 從文字開頭起算的數學式(不處理程式碼與圍欄),給行內解析器試探。
    public static func leadingSpan(in text: String) -> MathSpan? {
        let units = Array(text.utf16)
        guard let first = units.first else { return nil }
        if first == backslash { return bracketSpan(units, at: 0) }
        if first == dollar { return dollarSpan(units, at: 0) }
        return nil
    }

    private static func makeSpan(_ units: [UInt16], range: Range<Int>, contentRange: Range<Int>, kind: MathSpan.Kind)
        -> MathSpan? {
        let latex = String(decoding: units[contentRange], as: UTF16.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !latex.isEmpty else { return nil }
        return MathSpan(range: range, latex: latex, kind: kind)
    }

    /// `\(…\)` 與 `\[…\]`。
    private static func bracketSpan(_ units: [UInt16], at index: Int) -> MathSpan? {
        guard index + 1 < units.count else { return nil }
        let (closer, kind): (UInt16, MathSpan.Kind)
        switch units[index + 1] {
        case unit("("): (closer, kind) = (unit(")"), .inline)
        case unit("["): (closer, kind) = (unit("]"), .display)
        default: return nil
        }
        var cursor = index + 2
        while cursor + 1 < units.count {
            if units[cursor] == backslash {
                if units[cursor + 1] == closer {
                    return makeSpan(
                        units, range: index..<(cursor + 2), contentRange: (index + 2)..<cursor, kind: kind)
                }
                cursor += 2
            } else {
                cursor += 1
            }
        }
        return nil
    }

    /// `$$…$$` 與 `$…$`;單個錢字號要貼著內容,結尾後面不能是數字(避開 `$5 和 $10`)。
    private static func dollarSpan(_ units: [UInt16], at index: Int) -> MathSpan? {
        if index + 1 < units.count, units[index + 1] == dollar {
            var cursor = index + 2
            while cursor + 1 < units.count {
                if units[cursor] == backslash {
                    cursor += 2
                } else if units[cursor] == dollar, units[cursor + 1] == dollar {
                    return makeSpan(
                        units, range: index..<(cursor + 2), contentRange: (index + 2)..<cursor, kind: .display)
                } else {
                    cursor += 1
                }
            }
            return nil
        }
        guard index + 1 < units.count, !isWhitespace(units[index + 1]) else { return nil }
        var cursor = index + 1
        while cursor < units.count {
            let unit = units[cursor]
            if unit == newline { return nil }
            if unit == backslash {
                cursor += 2
                continue
            }
            if unit == dollar {
                let followedByDigit = cursor + 1 < units.count && isDigit(units[cursor + 1])
                guard !isWhitespace(units[cursor - 1]), !followedByDigit else { return nil }
                return makeSpan(
                    units, range: index..<(cursor + 1), contentRange: (index + 1)..<cursor, kind: .inline)
            }
            cursor += 1
        }
        return nil
    }
}
