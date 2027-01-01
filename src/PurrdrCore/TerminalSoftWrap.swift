import Foundation

/// 終端機拷貝時,哪些列是自動折行(該併成一行)。全 app 只有這一條規則(#1745)。
///
/// 主機的 frame 逐列以游標定位重畫,模擬器的折行記號因此遺失,而且折行與剛好滿欄的真換行在 bytes 上完全一樣,
/// 所以不能從畫面猜。依據只有兩種,都沒有就保留換行(寧可多一個換行,不把兩個指令接成一個):
/// 1. 模擬器自己記得(原始 PTY 的登入 Shell、來源終端機的原始輸出、重排過的歷史)。整畫面重畫不會清掉舊記號,
///    畫之前要先清畫面(`PaneTerminalModel.fullFrameReset`);
/// 2. 主機的不折行文字(`pane.read` 的 `recent_unwrapped`)裡,上一整列緊接著下一列,
///    而且沒有另一處把同樣兩列分成兩行(分不出畫面上是哪一個)。折行的上一列一定排滿到最後一欄,
///    只有折在一個空白、或全形字放不下時空出最後一格;最後兩格以上是空的就不比對。
///
/// 已知限制:畫面拉寬之後,歷史裡以舊寬度收下的列保留換行。主機的 frame 沒有折行記號,舊寬度折出的列
/// 在新寬度下是「沒排滿的短列」;只憑去掉補白的短列到主機文字裡比對,會把剛好能接起來的兩個不相干的列併成一行。
public enum TerminalSoftWrap {
    public struct Row: Equatable, Sendable {
        public var text: String
        public var selected: String
        public var isWrapped: Bool
        public var startsWide: Bool

        public init(text: String, selected: String? = nil, isWrapped: Bool = false, startsWide: Bool = false) {
            self.text = text
            self.selected = selected ?? text
            self.isWrapped = isWrapped
            self.startsWide = startsWide
        }
    }

    /// - Parameter hostText: 主機的不折行文字;沒有就給 `nil`。
    public static func text(_ rows: [Row], hostText: String?) -> String {
        var index = HostIndex(hostText ?? "")
        return text(rows, index: &index)
    }

    /// 主機文字的索引,只建一次:每行去掉行尾空白後以換行相接,再記每 4 bytes 出現在哪裡。
    /// 查一個字串只驗它最少見的那 4 bytes 出現的位置,查過的記住(長歷史有大量重複的列)。
    package struct HostIndex {
        private static let width = 4
        private let bytes: [UInt8]
        private var positions: [UInt32: [Int]] = [:]
        private var found: [String: Bool] = [:]
        /// 逐字比對過幾次(測試以此守住長歷史的成本)。
        package private(set) var comparisons = 0

        package init(_ text: String) {
            bytes = Array(text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { TerminalSoftWrap.trimmingEnd($0) }.joined(separator: "\n").utf8)
            guard bytes.count >= Self.width else { return }
            for start in 0...(bytes.count - Self.width) { positions[Self.gram(bytes, at: start), default: []].append(start) }
        }

        private static func gram(_ bytes: [UInt8], at start: Int) -> UInt32 {
            bytes[start..<start + width].reduce(0) { $0 << 8 | UInt32($1) }
        }

        /// `needle` 是不是主機文字的一段(可以跨行)。
        package mutating func contains(_ needle: String) -> Bool {
            if let known = found[needle] { return known }
            let result = search(Array(needle.utf8))
            found[needle] = result
            return result
        }

        private mutating func search(_ needle: [UInt8]) -> Bool {
            guard !needle.isEmpty, needle.count <= bytes.count else { return false }
            var offset = 0
            var starts: [Int]
            if needle.count < Self.width {
                starts = Array(0...(bytes.count - needle.count))
            } else {
                starts = positions[Self.gram(needle, at: 0)] ?? []
                for candidate in 1..<(needle.count - Self.width + 1) where !starts.isEmpty {
                    let other = positions[Self.gram(needle, at: candidate)] ?? []
                    if other.count < starts.count { (offset, starts) = (candidate, other) }
                }
            }
            for position in starts {
                let start = position - offset
                guard start >= 0, start + needle.count <= bytes.count else { continue }
                comparisons += 1
                if bytes[start..<start + needle.count].elementsEqual(needle) { return true }
            }
            return false
        }
    }

    package static func text(_ rows: [Row], index: inout HostIndex) -> String {
        var lines: [String] = []
        var line = ""
        for (position, row) in rows.enumerated() {
            let next = position + 1 < rows.count ? rows[position + 1] : nil
            let selected = spaced(row.selected)
            switch next.flatMap({ join(row, $0, index: &index) }) {
            case .whole?: line += selected
            // 放不下全形字而空出的最後一格不是內容(跨列的選取,上一列一定選到列尾)。
            case .droppingFiller?: line += selected.dropLast()
            case nil:
                lines.append(trimmingEnd(line + selected))
                line = ""
            }
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    private enum Join { case whole, droppingFiller }

    /// `lower` 是不是 `upper` 折下來的。
    private static func join(_ upper: Row, _ lower: Row, index: inout HostIndex) -> Join? {
        // 模擬器折行時沒寫過的格(`\0`)只有全形字放不下的那一格。
        if lower.isWrapped { return upper.text.hasSuffix("\u{0}") && lower.startsWide ? .droppingFiller : .whole }
        // 便宜的條件:最後兩格都是空的,沒排滿,不可能是折行。
        guard !upper.text.utf8.suffix(2).allSatisfy({ $0 == 0 || $0 == UInt8(ascii: " ") }) else { return nil }
        let full = spaced(upper.text), head = trimmingEnd(spaced(lower.text))
        let tail = trimmingEnd(full)
        guard !tail.isEmpty, !head.isEmpty, !index.contains(tail + "\n" + head) else { return nil }
        if index.contains(full + head) { return .whole }
        if lower.startsWide, full.hasSuffix(" "), index.contains(full.dropLast() + head) { return .droppingFiller }
        return nil
    }

    private static func spaced(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{0}", with: " ")
    }

    private static func trimmingEnd(_ text: some StringProtocol) -> String {
        var text = Substring(text)
        while text.last == " " || text.last == "\r" { text.removeLast() }
        return String(text)
    }
}
