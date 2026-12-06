import Foundation

/// 引用回覆(#894,spec #888 A8):把 Agent 訊息的一段文字轉成 `>` 引用格式。
public enum QuoteReply {
    /// 每一行加 `> `、空行用 `>`;頭尾的空白行與行尾空白去掉。只有空白時回 `nil`(不引用)。
    public static func quote(_ text: String) -> String? {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                var line = Substring(line)
                while let last = line.last, last.isWhitespace { line.removeLast() }
                return String(line)
            }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        guard !lines.isEmpty else { return nil }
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
