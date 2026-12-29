/// 送出評論前重新確認差異的比對規則(#1723;與桌面版 purrdr.desktop#119 一致)。
public enum GitReviewRecheck {
    public enum Verdict: Sendable, Equatable {
        /// 那一行沒變(行號相同);帶目前差異裡的那一行。
        case unchanged(GitDiffLine)
        /// 那一行沒變、只是換了行號。
        case moved(GitDiffLine)
        /// 改了、不見了，或分不出是哪一處。
        case changed
        /// 檔案已經不在變更裡、被刪除或改名。
        case fileGone
        /// 讀不到可比對的差異(過大、不顯示)。
        case unreadable
    }

    /// - Parameter current: 只讀這個檔案重新取得的差異。
    public static func verdict(for comment: GitReviewComment, in current: GitDiffSet) -> Verdict {
        guard let file = current.files.first(where: { $0.path == comment.path }) else { return .fileGone }
        // 評論寫下時檔案還在,現在整個刪除(改名時舊路徑也是這樣)。
        if file.kind == .deleted, comment.fileKind != .deleted { return .fileGone }
        switch file.content {
        case .omitted(.binary): return .changed
        case .omitted: return .unreadable
        case .hunks(let text):
            let lines = GitDiffLines.parse(text)
            if lines == comment.fileLines { return .unchanged(comment.line) }
            guard let found = find(comment.line, from: comment.fileLines, in: lines) else { return .changed }
            return found.number == comment.line.number ? .unchanged(found) : .moved(found)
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

    /// 與 `target` 同一側、內容相同的行。刪除的行只在舊檔那一側比;新增與前後文都在新檔那一側
    /// (新增的行提交後會變成前後文)。
    private static func candidates(like target: GitDiffLine, in lines: [GitDiffLine]) -> [Candidate] {
        let removed = target.kind == .removed
        let hunks = lines.split { $0.kind == .hunkHeader }
        return hunks.flatMap { hunk in
            let side = hunk.filter { removed ? $0.oldLine != nil : $0.newLine != nil }
            return side.indices.compactMap { index -> Candidate? in
                let line = side[index]
                guard line.text == target.text, (line.kind == .removed) == removed else { return nil }
                return Candidate(
                    line: line,
                    before: side[max(side.startIndex, index - 2)..<index].map(\.text),
                    after: side[(index + 1)..<min(side.endIndex, index + 3)].map(\.text))
            }
        }
    }
}
