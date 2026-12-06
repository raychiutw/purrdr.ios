import Foundation

/// 引用回覆(#894,spec #888 A8):把 Agent 訊息的一段文字轉成 `>` 引用格式。
public enum QuoteReply {
    /// 每一行加 `> `、空行用 `>`;頭尾的空白行去掉,行尾空白保留(硬換行),空行前與最後一行的尾端空白去掉;CRLF 與單獨的 CR 都當換行。只有空白時回 `nil`(不引用)。
    public static func quote(_ text: String) -> String? {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            // 只有空白的行當空行;其餘保留行尾空白,Markdown 的硬換行(行尾兩個空格)才不會消失。
            line.allSatisfy(\.isWhitespace) ? "" : String(line)
        }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        guard !lines.isEmpty else { return nil }
        // 後面沒有文字接著的行(空行前、最後一行),尾端空白沒有意義(硬換行要後面還有文字才算)。
        for index in lines.indices where index == lines.count - 1 || lines[index + 1].isEmpty {
            while let c = lines[index].last, c.isWhitespace { lines[index].removeLast() }
        }
        return lines.map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
    }

    /// 把引用接到輸入列文字後面(中間隔一個空行),後面留一個空行讓使用者接著打字。
    public static func appending(_ text: String, to draft: String) -> String? {
        guard let quoted = quote(text) else { return nil }
        var base = draft
        while let last = base.last, last.isNewline { base.removeLast() }
        return (base.isEmpty ? "" : base + "\n\n") + quoted + "\n\n"
    }
}
