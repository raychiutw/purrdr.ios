/// 送出評論前重新確認差異的比對規則(#1723;與桌面版 purrdr.desktop#119 一致)。
public enum GitReviewRecheck {
    public enum Verdict: Sendable, Equatable {
        /// 那一行沒變(行號相同);帶目前差異裡的那一行。
        case unchanged(GitDiffLine)
        /// 那一行沒變、只是換了行號。
        case moved(GitDiffLine)
        /// 要使用者決定。
        case flagged(GitReviewIssue)
    }

    /// 寧可多問:送到錯的行比多問一次糟。
    /// - 整份差異完全相同:沒變。
    /// - 否則要有證據:原本的鄰行全部相同(原本沒有前或後鄰行時,那一側新差異也要沒有),而且其中至少一行
    ///   有文字或數字(空行與括號到處都一樣,不算)。行號相同是沒變;行號不同時,新舊差異裡同內容、同種類的行
    ///   都只有一處才算移動。
    /// - 其餘都當成變了。
    /// - Parameter current: 只讀這個檔案重新取得的差異。
    public static func verdict(for comment: GitReviewComment, in current: GitDiffSet) -> Verdict {
        guard let file = current.files.first(where: { $0.path == comment.path }) else { return .flagged(.fileGone) }
        // 評論寫下時檔案還在,現在整個刪除(改名時舊路徑也是這樣)。
        if file.kind == .deleted, comment.file.kind != .deleted { return .flagged(.fileGone) }
        switch file.content {
        case .omitted(.binary): return .flagged(.lineChanged)
        case .omitted: return .flagged(.unreadable)
        case .hunks(let text):
            let lines = GitDiffLines.parse(text)
            if lines == comment.file.lines { return .unchanged(comment.line) }
            let olds = candidates(like: comment.line, in: comment.file.lines)
            guard let original = olds.first(where: { $0.line.id == comment.line.id }),
                  (original.before + original.after).contains(where: { $0.contains { $0.isLetter || $0.isNumber } })
            else { return .flagged(.lineChanged) }
            let news = candidates(like: comment.line, in: lines)
            func keepsSurroundings(_ candidate: Candidate) -> Bool {
                (original.before.isEmpty ? candidate.before.isEmpty : Array(candidate.before.suffix(original.before.count)) == original.before)
                    && (original.after.isEmpty ? candidate.after.isEmpty : Array(candidate.after.prefix(original.after.count)) == original.after)
            }
            if let same = news.first(where: { $0.line.number == comment.line.number && keepsSurroundings($0) }) {
                return .unchanged(same.line)
            }
            guard olds.count == 1, news.count == 1, let only = news.first, keepsSurroundings(only)
            else { return .flagged(.lineChanged) }
            return .moved(only.line)
        }
    }

    /// 一行與它在同一段裡、同一側檔案的前後各兩行。
    private struct Candidate {
        var line: GitDiffLine
        var before: [String]
        var after: [String]
    }

    /// 與 `target` 內容、種類都相同的行。鄰行取同一側檔案的:刪除的行看舊檔,新增與前後文看新檔。
    private static func candidates(like target: GitDiffLine, in lines: [GitDiffLine]) -> [Candidate] {
        let removed = target.kind == .removed
        let hunks = lines.split { $0.kind == .hunkHeader }
        return hunks.flatMap { hunk in
            let side = hunk.filter { removed ? $0.oldLine != nil : $0.newLine != nil }
            return side.indices.compactMap { index -> Candidate? in
                let line = side[index]
                guard line.text == target.text, line.kind == target.kind else { return nil }
                return Candidate(
                    line: line,
                    before: side[max(side.startIndex, index - 2)..<index].map(\.text),
                    after: side[(index + 1)..<min(side.endIndex, index + 3)].map(\.text))
            }
        }
    }
}
