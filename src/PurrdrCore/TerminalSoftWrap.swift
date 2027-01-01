import Foundation

/// 終端機拷貝時,哪些列是自動折行(該併成一行)。全 app 只有這一條規則(#1745)。
///
/// 主機的 frame 逐列以游標定位重畫,模擬器的折行記號因此遺失,而且折行與剛好滿欄的真換行在 bytes 上完全一樣,
/// 所以不能從畫面猜。依據只有兩種,都沒有就保留換行(寧可多一個換行,不把兩個指令接成一個):
/// 1. 模擬器自己記得(原始 PTY 的登入 Shell、來源終端機的原始輸出、重排過的歷史)。整畫面重畫不會清掉舊記號,
///    畫之前要先清畫面(`PaneTerminalModel.fullFrameReset`);
/// 2. 主機的不折行文字(`pane.read` 的 `recent_unwrapped`)裡,上一整列緊接著下一列,
///    而且沒有另一處把同樣兩列分成兩行(分不出畫面上是哪一個)。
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

    /// - Parameter hostText: 主機的不折行文字;沒有就給空字串。
    public static func text(_ rows: [Row], hostText: String) -> String {
        let host = hostText.split(separator: "\n", omittingEmptySubsequences: false).map { trimmingEnd($0) }
        var lines: [String] = []
        var line = ""
        for (index, row) in rows.enumerated() {
            let next = index + 1 < rows.count ? rows[index + 1] : nil
            let selected = spaced(row.selected)
            switch next.flatMap({ join(row, $0, host: host) }) {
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
    private static func join(_ upper: Row, _ lower: Row, host: [String]) -> Join? {
        // 模擬器折行時沒寫過的格(`\0`)只有全形字放不下的那一格。
        if lower.isWrapped { return upper.text.hasSuffix("\u{0}") && lower.startsWide ? .droppingFiller : .whole }
        let full = spaced(upper.text), head = trimmingEnd(spaced(lower.text))
        let tail = trimmingEnd(full)
        guard !tail.isEmpty, !head.isEmpty,
              !zip(host, host.dropFirst()).contains(where: { $0.hasSuffix(tail) && $1.hasPrefix(head) })
        else { return nil }
        if host.contains(where: { $0.contains(full + head) }) { return .whole }
        if lower.startsWide, full.hasSuffix(" "), host.contains(where: { $0.contains(full.dropLast() + head) }) {
            return .droppingFiller
        }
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
