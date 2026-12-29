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
    /// - 整份差異完全相同,或行號、內容與前後鄰行都相同:沒變。
    /// - 移動:新舊差異裡同內容、同種類的行都只有一處,原本有的鄰行全部相同,而且其中至少一行有文字或數字
    ///   (空行與括號到處都一樣,不算證據)。
    /// - 其餘(含沒有任何鄰行)都當成變了。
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
                  !(original.before.isEmpty && original.after.isEmpty)
            else { return .flagged(.lineChanged) }
            let news = candidates(like: comment.line, in: lines)
            func keepsSurroundings(_ candidate: Candidate) -> Bool {
                Array(candidate.before.suffix(original.before.count)) == original.before
                    && Array(candidate.after.prefix(original.after.count)) == original.after
            }
            if let same = news.first(where: { $0.line.number == comment.line.number && keepsSurroundings($0) }) {
                return .unchanged(same.line)
            }
            let hasSubstance = (original.before + original.after).contains { $0.contains { $0.isLetter || $0.isNumber } }
            guard olds.count == 1, news.count == 1, let only = news.first, keepsSurroundings(only), hasSubstance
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

    /// 找出 `target` 在新差異裡的那一行;分不出是哪一處時是 `nil`,不猜。
    private static func find(_ target: GitDiffLine, from old: [GitDiffLine], in new: [GitDiffLine]) -> GitDiffLine? {
        let olds = candidates(like: target, in: old)
        guard let original = olds.first(where: { $0.line.id == target.id }) else { return nil }
        let news = candidates(like: target, in: new)
        if olds.count == 1, news.count == 1, let only = news.first {
            // 只有一處:前後至少一邊的鄰行要相同,否則可能只是剛好一樣的另一行(例如 `}`)。
            let sameBefore = original.before.last != nil && original.before.last == only.before.last
            let sameAfter = original.after.first != nil && original.after.first == only.after.first
            let identical = original.before == only.before && original.after == only.after
            return sameBefore || sameAfter || identical ? only.line : nil
        }
        // 好幾處:前後文完全相同、而且新舊都只有一處符合才算。
        func sameSurroundings(_ candidate: Candidate) -> Bool { candidate.before == original.before && candidate.after == original.after }
        guard olds.count(where: sameSurroundings) == 1 else { return nil }
        let matches = news.filter(sameSurroundings)
        return matches.count == 1 ? matches.first?.line : nil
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
