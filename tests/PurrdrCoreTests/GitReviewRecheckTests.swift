import PurrdrCore
import PurrdrTestSupport
import Testing

/// 送出評論前重新確認差異(#1723):評論記下的行與當時的差異,對上重新讀到的差異。
@Suite("送出前重新確認差異")
struct GitReviewRecheckTests {
    enum Expected: Sendable, Equatable {
        case unchanged(Int)
        case moved(Int)
        case changed
        case fileGone
        case unreadable
    }

    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var before: String
        /// 評論寫在 `before` 的第幾行(含 hunk 標頭，0 起)。
        var line: Int
        var after: GitFileDiff.Content?
        var kind: GitChangeKind = .modified
        var afterKind: GitChangeKind = .modified
        var expected: Expected
        var testDescription: String { name }
    }

    static let base = "@@ -10,3 +10,4 @@\n func a() {\n-  old()\n+  new()\n+  more()\n }\n"
    /// 兩個一模一樣的區塊。
    static let twins = "@@ -1,2 +1,4 @@\n a\n+x\n+}\n b\n@@ -20,2 +22,4 @@\n a\n+x\n+}\n b\n"
    /// 同樣的行、前後文不同。
    static let apart = "@@ -1,2 +1,4 @@\n one\n+log()\n+done()\n two\n@@ -20,2 +22,4 @@\n three\n+log()\n+stop()\n four\n"

    static let cases: [Case] = [
        Case(name: "差異完全沒變", before: base, line: 3, after: .hunks(base), expected: .unchanged(11)),
        Case(
            name: "別處改了、行號不變", before: base, line: 3,
            after: .hunks("@@ -10,3 +10,4 @@\n func a() {\n-  old()\n+  new()\n+  more()\n }\n@@ -50 +51 @@\n-q\n+r\n"),
            expected: .unchanged(11)),
        Case(
            name: "上面插了行、移到新的行號", before: base, line: 3,
            after: .hunks("@@ -10,3 +10,6 @@\n+// one\n+// two\n func a() {\n-  old()\n+  new()\n+  more()\n }\n"), expected: .moved(13)),
        Case(
            name: "那一行改了", before: base, line: 3,
            after: .hunks("@@ -10,3 +10,4 @@\n func a() {\n-  old()\n+  newer()\n+  more()\n }\n"), expected: .changed),
        Case(name: "新增的行被拿掉", before: base, line: 3, after: .hunks("@@ -10,3 +10,3 @@\n func a() {\n-  old()\n+  more()\n }\n"), expected: .changed),
        Case(name: "刪除的行還是刪除的", before: base, line: 2, after: .hunks(base), expected: .unchanged(11)),
        Case(name: "刪除的行被放回去了", before: base, line: 2, after: .hunks("@@ -10,3 +10,4 @@\n func a() {\n   old()\n+  more()\n }\n"), expected: .changed),
        Case(name: "新增的行提交後成了前後文:種類不同就問", before: base, line: 3, after: .hunks("@@ -10,4 +10,5 @@\n func a() {\n   new()\n+  extra()\n   more()\n"), expected: .changed),
        Case(
            name: "前後的行都換了、不確定是同一行", before: base, line: 3,
            after: .hunks("@@ -30 +30,3 @@\n+if x {\n+  new()\n+  y()\n"), expected: .changed),
        Case(name: "整個檔案不在變更裡", before: base, line: 3, after: nil, expected: .fileGone),
        Case(
            name: "檔案改名或刪除：舊路徑只剩刪除", before: base, line: 2,
            after: .hunks("@@ -10,3 +0,0 @@\n-func a() {\n-  old()\n-}\n"), afterKind: .deleted, expected: .fileGone),
        Case(
            name: "原本就是刪除的檔案", before: "@@ -1,2 +0,0 @@\n-a\n-b\n", line: 1,
            after: .hunks("@@ -1,2 +0,0 @@\n-a\n-b\n"), kind: .deleted, afterKind: .deleted, expected: .unchanged(1)),
        Case(name: "差異過大讀不到", before: base, line: 3, after: .omitted(.tooLarge), expected: .unreadable),
        Case(name: "不顯示內容的檔案", before: base, line: 3, after: .omitted(.excluded), expected: .unreadable),
        Case(name: "變成二進位檔", before: base, line: 3, after: .omitted(.binary), expected: .changed),
        Case(name: "重複的行、整份差異沒變", before: twins, line: 8, after: .hunks(twins), expected: .unchanged(24)),
        Case(
            name: "一模一樣的兩處，分不出是哪一處", before: twins, line: 8,
            after: .hunks("@@ -1,2 +1,4 @@\n a\n+x\n+}\n b\n@@ -20,2 +23,4 @@\n a\n+x\n+}\n b\n"), expected: .changed),
        Case(
            name: "一模一樣的兩處少了一處", before: twins, line: 8,
            after: .hunks("@@ -1,2 +1,4 @@\n a\n+x\n+}\n b\n"), expected: .changed),
        Case(
            name: "重複的行換了行號:不只一處就問", before: apart, line: 7,
            after: .hunks("@@ -1,2 +1,5 @@\n+zero\n one\n+log()\n+done()\n two\n@@ -20,2 +23,4 @@\n three\n+log()\n+stop()\n four\n"),
            expected: .changed),
        Case(
            name: "評論的那一處拿掉、只剩同樣的另一行", before: apart, line: 7,
            after: .hunks("@@ -1,2 +1,4 @@\n one\n+log()\n+done()\n two\n"), expected: .changed),
        Case(
            name: "拿掉後在別處新增一樣的兩行:只有括號的鄰行不算證據", before: "@@ -10,0 +11,2 @@\n+  return nil\n+}\n", line: 1,
            after: .hunks("@@ -40,0 +41,2 @@\n+  return nil\n+}\n"), expected: .changed),
        Case(
            name: "鄰行只有空行不算證據", before: "@@ -10,0 +11,2 @@\n+value\n+\n", line: 1,
            after: .hunks("@@ -40,0 +41,2 @@\n+value\n+\n"), expected: .changed),
        Case(
            name: "完全沒有鄰行", before: "@@ -10,0 +11 @@\n+let answer = 42\n", line: 1,
            after: .hunks("@@ -40,0 +41 @@\n+let answer = 42\n"), expected: .changed),
        Case(
            name: "原本的鄰行要全部相同", before: "@@ -10,0 +11,3 @@\n+start()\n+run()\n+stop()\n", line: 2,
            after: .hunks("@@ -40,0 +41,3 @@\n+start()\n+run()\n+reset()\n"), expected: .changed),
        Case(
            name: "整檔新增的檔案移動:鄰行有內容且全部相同", before: "@@ -0,0 +1,3 @@\n+start()\n+run()\n+stop()\n", line: 2,
            after: .hunks("@@ -0,0 +1,4 @@\n+// head\n+start()\n+run()\n+stop()\n"), expected: .moved(3)),
        Case(
            name: "同一行號但鄰行只有括號", before: "@@ -10,0 +11,2 @@\n+  return nil\n+}\n", line: 1,
            after: .hunks("@@ -10,0 +11,3 @@\n+  return nil\n+}\n+x()\n"), expected: .changed),
        Case(
            name: "整份差異相同就算鄰行只有括號也沒變", before: "@@ -10,0 +11,2 @@\n+  return nil\n+}\n", line: 1,
            after: .hunks("@@ -10,0 +11,2 @@\n+  return nil\n+}\n"), expected: .unchanged(11)),
        Case(
            name: "原本是第一行,新的前面多了行", before: "@@ -0,0 +1,3 @@\n+start()\n+run()\n+stop()\n", line: 1,
            after: .hunks("@@ -0,0 +1,4 @@\n+// head\n+start()\n+run()\n+stop()\n"), expected: .changed),
        Case(
            name: "原本是最後一行,新的後面多了行", before: "@@ -0,0 +1,3 @@\n+start()\n+run()\n+stop()\n", line: 3,
            after: .hunks("@@ -0,0 +1,4 @@\n+start()\n+run()\n+stop()\n+// tail\n"), expected: .changed),
    ]

    @Test("比對結果", arguments: cases)
    func verdict(_ test: Case) throws {
        let lines = GitDiffLines.parse(test.before)
        let comment = try GitReviewComment(
            path: "a.swift", line: lines.element(at: test.line), body: "改", file: GitReviewFile(kind: test.kind, lines: lines))
        let current = GitDiffSet(
            files: test.after.map { [GitFileDiff(path: "a.swift", kind: test.afterKind, content: $0)] } ?? [], truncated: false)

        let verdict: Expected = switch GitReviewRecheck.verdict(for: comment, in: current) {
        case .unchanged(let line): .unchanged(line.number ?? -1)
        case .moved(let line): .moved(line.number ?? -1)
        case .flagged(.lineChanged): .changed
        case .flagged(.fileGone): .fileGone
        case .flagged(.unreadable): .unreadable
        }

        #expect(verdict == test.expected)
    }
}
