import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 變更頁(#310):變更清單(種類、+/−)→ 單檔 diff,在行上寫評論，最後組成一則訊息。
@MainActor
@Suite("變更頁")
struct ChangesModelTests {
    static let cwd = "/Users/demo/Projects/ledger"
    static let csv = "@@ -40,2 +40,3 @@\n func field() {\n-  return v\n+  guard ok else { return v }\n+  return quoted(v)\n"
    static let readme = "@@ -1,3 +1,3 @@\n # Ledger\n \n-Old.\n+New.\n"

    static let status = GitWorkingTreeStatus(branch: "master", files: [
        GitChange(path: "README.md", kind: .modified),
        GitChange(path: "Sources/CSVExport.swift", kind: .modified),
        GitChange(path: "logo.png", kind: .added),
        GitChange(path: "big.json", kind: .untracked),
    ])
    static let diffs = GitDiffSet(files: [
        GitFileDiff(path: "README.md", kind: .modified, content: .hunks(readme)),
        GitFileDiff(path: "Sources/CSVExport.swift", kind: .modified, content: .hunks(csv)),
        GitFileDiff(path: "logo.png", kind: .added, content: .omitted(.binary)),
        GitFileDiff(path: "big.json", kind: .untracked, content: .omitted(.tooLarge)),
    ], truncated: true)

    static func model(_ reader: FakeGitChanges, canSend: Bool = true) -> ChangesModel {
        ChangesModel(
            reader: reader, cwd: cwd, sessionID: "s1", canSend: { canSend }, currentSessionID: { "s1" }, latestSessionID: { "s1" })
    }

    @Test("讀變更清單：分支、每個檔案的種類與 +/−;不顯示 diff 的檔案沒有行數")
    func loadsChangedFiles() async {
        let reader = FakeGitChanges(status: Self.status, diffs: Self.diffs)
        let model = Self.model(reader)

        await model.load()

        #expect(model.phase == .loaded)
        #expect(model.branch == "master")
        #expect(model.files.map(\.path) == ["README.md", "Sources/CSVExport.swift", "logo.png", "big.json"])
        #expect(model.files.map(\.kind) == [.modified, .modified, .added, .untracked])
        #expect(model.files.map(\.stats) == [GitDiffStats(added: 1, removed: 1), GitDiffStats(added: 2, removed: 1), nil, nil])
        #expect(await reader.requests == [.status(cwd: Self.cwd), .diff(cwd: Self.cwd, path: nil)])
    }

    @Test("第一次載入固定先讀清單、再讀 diff(不並行,請求順序是確定的);清單失敗就不讀 diff")
    func loadReadsStatusThenDiffDeterministically() async {
        let reader = FakeGitChanges(status: Self.status, diffs: Self.diffs)
        await Self.model(reader).load()
        #expect(await reader.requests == [.status(cwd: Self.cwd), .diff(cwd: Self.cwd, path: nil)])
        let failing = FakeGitChanges(failing: GitChangesError.notGitRepository)
        await Self.model(failing).load()
        #expect(await failing.requests == [.status(cwd: Self.cwd)])
    }

    @Test("單檔 diff:已讀過的直接用;二進位顯示原因;總量截斷而過大的檔案單獨再讀一次")
    func fileDiffs() async {
        let reader = FakeGitChanges(status: Self.status, diffs: Self.diffs)
        await reader.setFileDiff(GitDiffSet(files: [
            GitFileDiff(path: "big.json", kind: .untracked, content: .hunks("@@ -0,0 +1 @@\n+{}\n")),
        ], truncated: false), for: "big.json")
        let model = Self.model(reader)
        await model.load()

        await model.loadDiff(of: "Sources/CSVExport.swift")
        await model.loadDiff(of: "logo.png")
        await model.loadDiff(of: "big.json")

        #expect(model.diff(of: "Sources/CSVExport.swift") == .lines(GitDiffLines.parse(Self.csv)))
        #expect(model.diff(of: "logo.png") == .omitted(.binary))
        #expect(model.diff(of: "big.json") == .lines(GitDiffLines.parse("@@ -0,0 +1 @@\n+{}\n")))
        #expect(await reader.requests.last == .diff(cwd: Self.cwd, path: "big.json"))
        #expect(await reader.requests.count == 3)
    }

    @Test("讀取失敗依原因說明：不是 git repo、Agent 換了資料夾、要更新主機服務、不支援", arguments: [
        (GitChangesError.notGitRepository as any Error & Sendable, ChangesProblem.notGitRepository),
        (GitChangesError.cwdNotAllowed, .agentMoved),
        (GitChangesError.unsupported, .unsupported),
        (GitChangesError.gitNotInstalled, .gitNotInstalled),
        (HostServiceError.hostServiceUpdateRequired(.gitChanges, installedVersion: "0.6.0"), .hostServiceUpdateRequired(installedVersion: "0.6.0")),
        (HostServiceError.connectionLost, .failed),
    ])
    func failures(_ error: any Error & Sendable, _ problem: ChangesProblem) async {
        let model = Self.model(FakeGitChanges(failing: error))
        await model.load()
        #expect(model.phase == .failed(problem))
    }

    @Test("在行上寫評論：同一行再寫是改寫，清空是刪除;只算有內容的行")
    func commentsOnLines() async throws {
        let model = Self.model(FakeGitChanges(status: Self.status, diffs: Self.diffs))
        await model.load()
        let lines = GitDiffLines.parse(Self.csv)

        try model.setComment("先寫", on: lines.element(at: 3), in: "Sources/CSVExport.swift")
        try model.setComment("換行也要算", on: lines.element(at: 3), in: "Sources/CSVExport.swift")
        try model.setComment("為什麼刪", on: lines.element(at: 2), in: "Sources/CSVExport.swift")
        try model.setComment("標頭不能評", on: lines.element(at: 0), in: "Sources/CSVExport.swift")
        #expect(model.comments.count == 2)
        #expect(try model.comment(on: lines.element(at: 3), in: "Sources/CSVExport.swift")?.body == "換行也要算")

        try model.setComment("  ", on: lines.element(at: 2), in: "Sources/CSVExport.swift")
        try model.setComment("改成 New", on: GitDiffLines.parse(Self.readme).element(at: 4), in: "README.md")

        #expect(model.comments.count == 2)
        #expect(model.commentedFileCount == 2)
    }

    @Test("送出評論：依變更清單的檔案順序組成一則訊息，送出後清空")
    func takeReviewComposesMessage() async throws {
        let model = Self.model(FakeGitChanges(status: Self.status, diffs: Self.diffs))
        await model.load()
        try model.setComment("換行也要算", on: GitDiffLines.parse(Self.csv).element(at: 3), in: "Sources/CSVExport.swift")
        try model.setComment("改成 New", on: GitDiffLines.parse(Self.readme).element(at: 4), in: "README.md")

        let review = try #require(model.reviewAsIs())

        #expect(review.message == "README.md:3\n> +New.\n改成 New\n\nSources/CSVExport.swift:41\n> +  guard ok else { return v }\n換行也要算")
        #expect(model.handOff(review) { _, _ in true })
        #expect(model.comments.isEmpty)
        #expect(model.reviewAsIs() == nil)
    }

    @Test("唯讀裝置或聊天不能送出時：可以看 diff,不能送出評論")
    func cannotSendWhenChatCannot() async throws {
        let model = Self.model(FakeGitChanges(status: Self.status, diffs: Self.diffs), canSend: false)
        await model.load()
        try model.setComment("改成 New", on: GitDiffLines.parse(Self.readme).element(at: 4), in: "README.md")

        #expect(model.phase == .loaded)
        #expect(!model.canSendReview)
        #expect(model.reviewAsIs() == nil)
        #expect(model.comments.count == 1)
    }

    // MARK: - 送出前重新確認(#1723)

    static let csvPath = "Sources/CSVExport.swift"

    /// 讀好清單、在 CSV 的 `guard` 那一行(第 41 行)寫了評論。
    static func commented(canSend: Bool = true) async throws -> (ChangesModel, FakeGitChanges) {
        let reader = FakeGitChanges(status: status, diffs: diffs)
        let model = model(reader, canSend: canSend)
        await model.load()
        try model.setComment("換行也要算", on: GitDiffLines.parse(csv).element(at: 3), in: csvPath)
        return (model, reader)
    }

    static func changed(_ hunks: String) -> GitDiffSet {
        GitDiffSet(files: [GitFileDiff(path: csvPath, kind: .modified, content: .hunks(hunks))], truncated: false)
    }

    @Test("那一行沒變:只重新讀有評論的檔案,照常送出並清空")
    func sendsWhenUnchanged() async throws {
        let (model, reader) = try await Self.commented()

        let review = try #require(await model.prepareReview())

        #expect(review.message == "Sources/CSVExport.swift:41\n> +  guard ok else { return v }\n換行也要算")
        #expect(await reader.requests.dropFirst(2) == [.diff(cwd: Self.cwd, path: Self.csvPath)])
    }

    @Test("那一行只是移動:用新的行號送出")
    func sendsMovedLineNumber() async throws {
        let (model, reader) = try await Self.commented()
        await reader.setDiffs(Self.changed("@@ -40,2 +40,4 @@\n+// new\n func field() {\n-  return v\n+  guard ok else { return v }\n+  return quoted(v)\n"))

        let review = await model.prepareReview()

        #expect(review?.message.hasPrefix("Sources/CSVExport.swift:42\n") == true)
    }

    @Test("那一行變了:不送、標出來、差異換成新的;可以照樣送出")
    func flagsChangedLine() async throws {
        let (model, reader) = try await Self.commented()
        let newHunks = "@@ -40,2 +40,2 @@\n func field() {\n-  return v\n+  return quoted(v)\n"
        await reader.setDiffs(Self.changed(newHunks))

        #expect(await model.prepareReview() == nil)

        #expect(model.flaggedComments.map(\.issue) == [.lineChanged])
        #expect(model.diff(of: Self.csvPath) == .lines(GitDiffLines.parse(newHunks)))
        #expect(model.outdatedComments(in: Self.csvPath).map(\.body) == ["換行也要算"])
        #expect(try model.comment(on: GitDiffLines.parse(newHunks).element(at: 3), in: Self.csvPath) == nil)
        #expect(model.reviewAsIs()?.message == "Sources/CSVExport.swift (originally line 41)\n> +  guard ok else { return v }\n換行也要算")
    }

    @Test("檔案不在變更裡:標成檔案不見了;刪掉那則後沒有要決定的")
    func flagsMissingFile() async throws {
        let (model, reader) = try await Self.commented()
        await reader.setDiffs(GitDiffSet(files: [], truncated: false))

        #expect(await model.prepareReview() == nil)
        let flagged = try #require(model.flaggedComments.first)
        #expect(flagged.issue == .fileGone)

        model.updateComment(id: flagged.id, body: "")
        #expect(model.flaggedComments.isEmpty)
        #expect(model.comments.isEmpty)
    }

    @Test("重新讀取失敗:評論還在並標成讀不到;再試成功就送出")
    func readFailureKeepsCommentsAndRetries() async throws {
        let (model, reader) = try await Self.commented()
        await reader.setDiffFailure(HostServiceError.connectionLost)

        #expect(await model.prepareReview() == nil)
        #expect(model.flaggedComments.map(\.issue) == [.unreadable])
        #expect(!model.isCheckingReview)

        #expect(model.readFailure(of: Self.csvPath)?.descriptor.category == "HostServiceError")

        await reader.setDiffFailure(nil)
        #expect(await model.prepareReview() != nil)
    }

    @Test("確認中再按一次不會重複讀取或送出")
    func doesNotSendTwice() async throws {
        let (model, reader) = try await Self.commented()
        await reader.holdDiffs()
        let first = Task { await model.prepareReview() }
        await reader.waitForHeld()

        #expect(model.isCheckingReview)
        #expect(await model.prepareReview() == nil)
        #expect(model.reviewAsIs() == nil)

        await reader.releaseHeld()
        #expect(await first.value != nil)
        #expect(await reader.requests.count == 3)
    }

    @Test("取消或離開畫面:回來的結果作廢,評論留著")
    func cancelKeepsComments() async throws {
        let (model, reader) = try await Self.commented()
        await reader.holdDiffs()
        let check = Task { await model.prepareReview() }
        await reader.waitForHeld()

        model.cancelReview()
        #expect(!model.isCheckingReview)
        await reader.releaseHeld()

        #expect(await check.value == nil)
        #expect(model.comments.count == 1)
    }

    @Test("確認途中改了評論:這次不送")
    func editingWhileCheckingDoesNotSend() async throws {
        let (model, reader) = try await Self.commented()
        await reader.holdDiffs()
        let check = Task { await model.prepareReview() }
        await reader.waitForHeld()

        model.updateComment(id: try #require(model.comments.first).id, body: "改一下")
        await reader.releaseHeld()

        #expect(await check.value == nil)
        #expect(model.comments.map(\.body) == ["改一下"])
    }

    @Test("不能送出時不重新讀取")
    func doesNotCheckWhenCannotSend() async throws {
        let (model, reader) = try await Self.commented(canSend: false)

        #expect(await model.prepareReview() == nil)
        #expect(await reader.requests.count == 2)
    }

    @Test("下拉重新整理後,評論跟著那一行移動")
    func reloadMovesComments() async throws {
        let (model, reader) = try await Self.commented()
        let newHunks = "@@ -40,2 +40,4 @@\n+// new\n func field() {\n-  return v\n+  guard ok else { return v }\n+  return quoted(v)\n"
        await reader.setDiffs(Self.changed(newHunks))

        await model.load()

        #expect(try model.comment(on: GitDiffLines.parse(newHunks).element(at: 4), in: Self.csvPath)?.body == "換行也要算")
    }

    @Test("修改過時的評論就算決定了:下次不擋,訊息寫明是原本的第幾行")
    func editedOutdatedCommentDoesNotBlock() async throws {
        let (model, reader) = try await Self.commented()
        await reader.setDiffs(Self.changed("@@ -40,2 +40,2 @@\n func field() {\n-  return v\n+  return quoted(v)\n"))
        #expect(await model.prepareReview() == nil)

        model.updateComment(id: try #require(model.comments.first).id, body: "還是要檢查")

        #expect(model.flaggedComments.isEmpty)
        let message = await model.prepareReview()?.message
        #expect(message?.contains("Sources/CSVExport.swift (originally line 41)\n") == true)
    }

    @Test("確認通過不清評論:交給送出流程後才清")
    func preparingDoesNotDropComments() async throws {
        let (model, _) = try await Self.commented()

        #expect(await model.prepareReview() != nil)

        #expect(model.comments.count == 1)
    }

    static let changedHunks = "@@ -40,2 +40,2 @@\n func field() {\n-  return v\n+  return quoted(v)\n"

    @Test("改寫過的過時評論,差異又變了要再問一次")
    func decidedCommentIsAskedAgainWhenDiffChanges() async throws {
        let (model, reader) = try await Self.commented()
        await reader.setDiffs(Self.changed(Self.changedHunks))
        _ = await model.prepareReview()
        model.updateComment(id: try #require(model.comments.first).id, body: "還是要檢查")

        await reader.setDiffs(Self.changed("@@ -40,2 +40,2 @@\n func field() {\n-  return v\n+  return other(v)\n"))

        #expect(await model.prepareReview() == nil)
        #expect(model.flaggedComments.count == 1)
    }

    @Test("交給送出流程沒收下:評論留著")
    func rejectedHandOffKeepsComments() async throws {
        let (model, _) = try await Self.commented()
        let review = try #require(await model.prepareReview())

        #expect(!model.handOff(review) { _, _ in false })
        #expect(model.comments.count == 1)
    }

    @Test("準備好之後評論改過:不送舊的內容")
    func staleReviewIsNotHandedOff() async throws {
        let (model, _) = try await Self.commented()
        let review = try #require(await model.prepareReview())
        model.updateComment(id: try #require(model.comments.first).id, body: "改一下")

        var accepted: [String] = []
        #expect(!model.handOff(review) { message, _ in accepted.append(message); return true })
        #expect(accepted.isEmpty)
    }

    @Test("總量截斷、只列路徑的檔案,重新整理時不當成讀不到")
    func truncatedReloadDoesNotFlag() async throws {
        let (model, reader) = try await Self.commented()
        await reader.setDiffs(GitDiffSet(
            files: [GitFileDiff(path: Self.csvPath, kind: .modified, content: .omitted(.tooLarge))], truncated: true))

        await model.load()

        #expect(model.flaggedComments.isEmpty)
    }

    @Test("已經對不上的評論,之後讀不到也不會插回行下面", arguments: [true, false])
    func outdatedStaysOutdated(readThrows: Bool) async throws {
        let (model, reader) = try await Self.commented()
        await reader.setDiffs(Self.changed(Self.changedHunks))
        _ = await model.prepareReview()

        if readThrows {
            await reader.setDiffFailure(HostServiceError.connectionLost)
        } else {
            await reader.setDiffs(GitDiffSet(
                files: [GitFileDiff(path: Self.csvPath, kind: .modified, content: .omitted(.tooLarge))], truncated: false))
        }
        _ = await model.prepareReview()

        #expect(model.comments.map(\.issue) == [.lineChanged])
        #expect(model.outdatedComments(in: Self.csvPath).count == 1)
    }

    @Test("重新讀到不顯示內容時,原本顯示的行留著,並記下原因")
    func omittedResultKeepsShownLines() async throws {
        let (model, reader) = try await Self.commented()
        await reader.setDiffs(GitDiffSet(
            files: [GitFileDiff(path: Self.csvPath, kind: .modified, content: .omitted(.tooLarge))], truncated: false))

        _ = await model.prepareReview()

        #expect(model.diff(of: Self.csvPath) == .lines(GitDiffLines.parse(Self.csv)))
        #expect(model.readFailure(of: Self.csvPath)?.descriptor == ErrorDescriptor(category: "GitDiffOmitted", code: "tooLarge"))
    }

    @Test("兩個檔案只有一個讀不到:只標那一個")
    func oneFailingFileFlagsOnlyItsComments() async throws {
        let (model, reader) = try await Self.commented()
        try model.setComment("改成 New", on: GitDiffLines.parse(Self.readme).element(at: 4), in: "README.md")
        // 依路徑順序 CSV 後讀:失敗若錯標到別的檔案,不會被之後的成功蓋掉。
        await reader.setDiffFailure(HostServiceError.connectionLost, for: Self.csvPath)

        #expect(await model.prepareReview() == nil)

        #expect(model.flaggedComments.map(\.path) == [Self.csvPath])
        #expect(model.readFailure(of: "README.md") == nil)
    }

    @Test("確認的工作被取消:不送、不停在確認中")
    func cancelledTaskDoesNotSend() async throws {
        let (model, reader) = try await Self.commented()
        await reader.holdDiffs()
        let check = Task { await model.prepareReview() }
        await reader.waitForHeld()

        check.cancel()
        await reader.releaseHeld()

        #expect(await check.value == nil)
        #expect(!model.isCheckingReview)
        #expect(model.comments.count == 1)
    }

    @Test("按下送出後離開畫面:不回報結果、不送;再按一次可以重來")
    func leavingCancelsStartedReview() async throws {
        let (model, reader) = try await Self.commented()
        await reader.holdDiffs()
        var completions = 0
        model.startReview { _ in completions += 1 }
        let first = try #require(model.reviewCheck)
        await reader.waitForHeld()

        model.cancelReview()
        #expect(first.isCancelled)
        await reader.releaseHeld()
        await first.value
        #expect(completions == 0)

        model.startReview { _ in completions += 1 }
        await model.reviewCheck?.value
        #expect(completions == 1)
    }

    @Test("沿用評論要同一個工作目錄、同一個 session、而且還有評論")
    func reopenConditions() async throws {
        let (model, _) = try await Self.commented()

        #expect(model.canReopen(cwd: Self.cwd, sessionID: "s1"))
        #expect(!model.canReopen(cwd: "/other", sessionID: "s1"))
        #expect(!model.canReopen(cwd: Self.cwd, sessionID: "s2"))
        model.updateComment(id: try #require(model.comments.first).id, body: "")
        #expect(!model.canReopen(cwd: Self.cwd, sessionID: "s1"))
    }

    @Test("讀不到而照樣送出,也寫成原本的行號")
    func sendingUnreadableUsesOriginalLine() async throws {
        let (model, reader) = try await Self.commented()
        await reader.setDiffFailure(HostServiceError.connectionLost)
        #expect(await model.prepareReview() == nil)

        #expect(model.reviewAsIs()?.message.hasPrefix("Sources/CSVExport.swift (originally line 41)\n") == true)
    }
}
