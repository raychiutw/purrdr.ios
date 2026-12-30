import Foundation
import Observation
import PurrdrCore

/// 變更頁讀不到的原因(畫面依它說明)。
public enum ChangesProblem: Sendable, Equatable {
    /// 這種連線方式或主機讀不了(Windows 主機、Demo 以外沒有 git 的主機…)。
    case unsupported
    case notGitRepository
    /// 主機服務：Agent 已換資料夾或結束。
    case agentMoved
    /// 主機上沒有 git(SSH)。
    case gitNotInstalled
    /// HTTPS 主機的主機服務太舊。
    case hostServiceUpdateRequired(installedVersion: String?)
    case failed

    init(_ error: any Error) {
        switch error {
        case GitChangesError.unsupported: self = .unsupported
        case GitChangesError.notGitRepository: self = .notGitRepository
        case GitChangesError.cwdNotAllowed: self = .agentMoved
        case GitChangesError.gitNotInstalled: self = .gitNotInstalled
        case HostServiceError.hostServiceUpdateRequired(_, let installedVersion): self = .hostServiceUpdateRequired(installedVersion: installedVersion)
        default: self = .failed
        }
    }

    /// 給使用者看的一句原因;要更新主機服務的另有指令列,這裡是空的。
    public var message: String {
        switch self {
        case .unsupported: String(localized: "This host can’t show git changes yet.")
        case .notGitRepository: String(localized: "This folder isn’t tracked by git, so there are no changes to show.")
        case .agentMoved: String(localized: "The agent is no longer working in this folder. Go back and open the changes again.")
        case .gitNotInstalled: String(localized: "This host doesn’t have git yet. After you install it, tap Try Again.")
        case .hostServiceUpdateRequired: ""
        case .failed: String(localized: "Check the connection and try again.")
        }
    }
}

extension GitDiffOmission {
    /// 這個檔案沒有差異可看的原因。
    public var message: String {
        switch self {
        case .binary: String(localized: "This file isn’t text, so there’s no diff to show.")
        case .tooLarge: String(localized: "This diff is too large to show on this device.")
        case .excluded: String(localized: "Files that may hold credentials aren’t read.")
        case .unrecognized: String(localized: "This version of Purrdr can’t show this diff.")
        }
    }
}

/// 變更頁(#310,DESIGN.md「變更頁」):Agent 工作目錄的 git 變更清單(種類、+/−)→ 單檔 diff;
/// 在 diff 的行上寫評論，最後組成一則訊息交給聊天的送出管線(`ConversationModel.sendReview`)。
@MainActor
@Observable
public final class ChangesModel {
    public enum Phase: Sendable, Equatable {
        case loading
        case loaded
        case failed(ChangesProblem)
    }

    /// 變更清單的一列。
    public struct ChangedFile: Sendable, Equatable, Identifiable {
        public var path: String
        public var kind: GitChangeKind
        /// 有 diff 文字時的 +/− 行數。
        public var stats: GitDiffStats?

        public var id: String { path }
    }

    /// 一個檔案的 diff 狀態。
    public enum FileDiff: Sendable, Equatable {
        case loading
        case lines([GitDiffLine])
        case omitted(GitDiffOmission)
        case failed(ChangesProblem)
    }

    /// 檢查通過(或使用者選照樣送出)、還沒交給送出流程的評論。
    public struct PreparedReview: Sendable, Equatable {
        public let message: String
        public let sessionID: String?
        let comments: [GitReviewComment]
    }

    /// Agent 的工作目錄。
    public let cwd: String
    /// 開變更頁時的 Agent session,評論屬於它;換了就不送、不沿用。
    public let sessionID: String?
    public private(set) var phase: Phase = .loading
    public private(set) var branch: String?
    public private(set) var files: [ChangedFile] = []
    /// 依寫下的順序;送出時依檔案與行的順序排。
    public private(set) var comments: [GitReviewComment] = []
    /// 送出前正在重新讀取差異:這段期間不能再按送出。
    public private(set) var isCheckingReview = false
    /// 確認時重讀主機,發現 session 換了。
    private var foundSessionReplaced = false
    /// 正在進行的確認(畫面按下送出後的那一個)。
    public private(set) var reviewCheck: Task<Void, Never>?
    /// 讀不到的檔案各自的原因。
    private var readFailures: [String: DisplayedError] = [:]
    /// 每次取消或重新開啟就換一代,舊的確認回來後不再動任何東西。
    private var reviewGeneration = 0
    private var diffs: [String: FileDiff] = [:]
    /// 全部 diff 總量達上限：標成過大的檔案要單獨再讀。
    private var truncated = false

    private let reader: any GitChangesReading
    private let canSend: @MainActor () -> Bool
    /// 聊天目前知道的 session(不連網路)。
    private let currentSessionID: @MainActor () -> String?
    /// 向主機重讀的 session:變更頁蓋住聊天時聊天不輪詢,目前知道的可能是舊的。
    private let latestSessionID: @MainActor () async -> String?
    /// Agent 現在的工作目錄;不知道是 `nil`(不當成換了)。
    private let currentWorkingDirectory: @MainActor () -> String?

    /// - Parameter canSend: 聊天現在能不能送出(唯讀裝置、離線、Agent 不在時不能)。
    public init(
        reader: any GitChangesReading, cwd: String, sessionID: String?, canSend: @escaping @MainActor () -> Bool,
        currentSessionID: @escaping @MainActor () -> String?, latestSessionID: @escaping @MainActor () async -> String?,
        currentWorkingDirectory: @escaping @MainActor () -> String? = { nil }
    ) {
        self.reader = reader
        self.cwd = cwd
        self.sessionID = sessionID
        self.currentSessionID = currentSessionID
        self.latestSessionID = latestSessionID
        self.currentWorkingDirectory = currentWorkingDirectory
        self.canSend = canSend
    }

    /// 讀變更清單與全部 diff(算 +/−,點進檔案時不用再讀)。
    public func load() async {
        phase = .loading
        do {
            let (loadedStatus, loadedDiffs) = try await reader.gitChanges(cwd: cwd)
            truncated = loadedDiffs.truncated
            var byPath: [String: FileDiff] = [:]
            for file in loadedDiffs.files { byPath[file.path] = Self.fileDiff(file.content) }
            diffs = byPath
            branch = loadedStatus.branch
            files = loadedStatus.files.map { change in
                var stats: GitDiffStats?
                if case .lines(let lines)? = byPath[change.path] { stats = GitDiffStats(lines) }
                return ChangedFile(path: change.path, kind: change.kind, stats: stats)
            }
            phase = .loaded
            for path in Set(comments.map(\.path)) {
                let file = loadedDiffs.files.first { $0.path == path }
                // 總量截斷而只列路徑的檔案,等單獨讀到時再對。
                if loadedDiffs.truncated, file?.content == .omitted(.tooLarge) { continue }
                recheck(path, with: GitDiffSet(files: file.map { [$0] } ?? [], truncated: false))
            }
        } catch {
            phase = .failed(ChangesProblem(error))
        }
    }

    /// 打開單檔 diff:已讀過的直接用;還沒讀到、或總量截斷而標成過大的檔案單獨再讀一次。
    public func loadDiff(of path: String) async {
        switch diffs[path] {
        case .lines?, .omitted(.binary)?, .omitted(.excluded)?: return
        case .omitted(.tooLarge)? where !truncated: return
        default: break
        }
        diffs[path] = .loading
        do {
            let result = try await reader.gitDiff(cwd: cwd, path: path)
            guard let file = result.files.first(where: { $0.path == path }) else {
                diffs[path] = .failed(.failed)
                return
            }
            show(file)
            recheck(path, with: result)
        } catch {
            diffs[path] = .failed(ChangesProblem(error))
        }
    }

    public func diff(of path: String) -> FileDiff { diffs[path] ?? .loading }

    /// 插在這一行下面的評論;已經對不上的不在這裡(見 `outdatedComments(in:)`)。
    public func comment(on line: GitDiffLine, in path: String) -> GitReviewComment? {
        comments.first { $0.path == path && $0.line.id == line.id && !$0.isOutdated }
    }

    public func comment(id: GitReviewComment.ID) -> GitReviewComment? {
        comments.first { $0.id == id }
    }

    /// 這個檔案裡那一行已經變了的評論。
    public func outdatedComments(in path: String) -> [GitReviewComment] {
        comments.filter { $0.path == path && $0.isOutdated }
    }

    /// 要使用者決定的評論。
    public var flaggedComments: [GitReviewComment] { comments.filter(\.needsDecision) }

    /// 這個檔案上次為什麼讀不到。
    public func readFailure(of path: String) -> DisplayedError? { readFailures[path] }

    /// 還有沒送出的評論、而且工作目錄與 session 都沒換,才沿用這一份。
    public func canReopen(cwd: String, sessionID: String?) -> Bool {
        !comments.isEmpty && cwd == self.cwd && sessionID == self.sessionID
    }

    /// 寫下或改寫某一行的評論;空白是刪除。標頭與附註不能評論;對話換了之後不收新的(寫了也送不出去)。
    public func setComment(_ body: String, on line: GitDiffLine, in path: String) {
        guard line.isCommentable else { return }
        if let existing = comment(on: line, in: path) {
            updateComment(id: existing.id, body: body)
        } else if !Self.isBlank(body), !isConversationChanged {
            var lines: [GitDiffLine] = []
            if case .lines(let current)? = diffs[path] { lines = current }
            comments.append(GitReviewComment(
                path: path, line: line, body: body,
                file: GitReviewFile(kind: files.first { $0.path == path }?.kind ?? .modified, lines: lines)))
        }
    }

    /// 改寫一則評論;空白是刪除。
    public func updateComment(id: GitReviewComment.ID, body: String) {
        guard let index = comments.firstIndex(where: { $0.id == id }) else { return }
        if Self.isBlank(body) {
            comments.remove(at: index)
        } else {
            comments[index].body = body
            // 改寫一則對不上的評論就是已經決定。
            if comments[index].isOutdated { comments[index].isDecided = true }
        }
    }

    /// 有評論的檔案數。
    public var commentedFileCount: Int { Set(comments.map(\.path)).count }

    /// 聊天現在能不能送出(唯讀裝置、離線、Agent 不在時不能);評論照樣可以寫。
    public var canSendReview: Bool { !isConversationChanged && canSend() }

    /// 評論所屬的對話已經換了:不送,讓使用者拷貝或刪除。
    public var isConversationChanged: Bool {
        foundSessionReplaced || currentSessionID() != sessionID || currentWorkingDirectory().map { $0 != cwd } == true
    }

    /// 拷貝一則評論用的文字(位置、引用的行、內容)。
    public func copyText(of comment: GitReviewComment) -> String { message(of: [comment]) }

    /// 畫面按下送出:確認完呼叫 `completion`(有問題時是 `nil`);被取消就不呼叫。
    public func startReview(_ completion: @escaping @MainActor (PreparedReview?) -> Void) {
        start({ await self.prepareReview() }, completion)
    }

    /// 使用者選「照樣送出」:不再比對差異,但仍確認對話沒換。
    public func startSendAnyway(_ completion: @escaping @MainActor (PreparedReview?) -> Void) {
        start({ await self.prepareReviewAsIs() }, completion)
    }

    private func start(
        _ work: @escaping @MainActor () async -> PreparedReview?, _ completion: @escaping @MainActor (PreparedReview?) -> Void
    ) {
        guard reviewCheck == nil, !isCheckingReview else { return }
        reviewCheck = Task {
            let review = await work()
            guard !Task.isCancelled else { return }
            reviewCheck = nil
            completion(review)
        }
    }

    /// 送出前重新讀取有評論的檔案(#1723)。都沒變(或只是移動)時回傳要送的內容;有問題的評論在 `flaggedComments`、
    /// 回傳 `nil`。取消、確認中再按、讀取途中評論被改過都回傳 `nil`。評論一律留著,交給送出流程(`handOff`)後才清。
    public func prepareReview() async -> PreparedReview? {
        guard !isCheckingReview, canSendReview, !comments.isEmpty else { return nil }
        isCheckingReview = true
        let generation = reviewGeneration
        let checked = comments
        let commented = Set(checked.map(\.path))
        let order = files.map(\.path).filter(commented.contains) + commented.subtracting(files.map(\.path)).sorted()
        var results: [(path: String, result: Result<GitDiffSet, any Error>)] = []
        for path in order {
            // 逐檔讀:整份讀取總量太大時會只列路徑。
            let result: Result<GitDiffSet, any Error>
            do {
                result = .success(try await reader.gitDiff(cwd: cwd, path: path))
            } catch {
                result = .failure(error)
            }
            guard generation == reviewGeneration else { return nil }
            if Task.isCancelled {
                isCheckingReview = false
                return nil
            }
            results.append((path, result))
        }
        guard await confirmsSession(generation: generation) else { return nil }
        isCheckingReview = false
        for (path, result) in results {
            switch result {
            case .success(let set):
                if let file = set.files.first(where: { $0.path == path }) { show(file) }
                recheck(path, with: set)
            case .failure(let error):
                let problem = ChangesProblem(error)
                readFailures[path] = switch problem {
                case .failed, .hostServiceUpdateRequired: DisplayedError(error: error)
                default: DisplayedError(problem.message, error: error)
                }
                // 已經知道對不上的,讀不到時不要改回「只是讀不到」(那會讓它插回不相干的行下面)。
                for index in comments.indices where comments[index].path == path && !comments[index].isOutdated {
                    comments[index].issue = .unreadable
                }
            }
        }
        // 讀取途中新增或改過的評論沒有確認過(或使用者正在改),這次不送。
        guard comments.map(\.id) == checked.map(\.id), comments.map(\.body) == checked.map(\.body),
              flaggedComments.isEmpty
        else { return nil }
        return reviewAsIs()
    }

    /// 不再確認、照目前的評論組成(確認通過,或使用者選「照樣送出」);不能送出、確認中或沒有評論時是 `nil`。
    public func reviewAsIs() -> PreparedReview? {
        guard !isCheckingReview, canSendReview, !comments.isEmpty else { return nil }
        let message = message(of: comments)
        guard !message.isEmpty else { return nil }
        return PreparedReview(message: message, sessionID: sessionID, comments: comments)
    }

    private func prepareReviewAsIs() async -> PreparedReview? {
        guard !isCheckingReview, canSendReview else { return nil }
        isCheckingReview = true
        guard await confirmsSession(generation: reviewGeneration) else { return nil }
        isCheckingReview = false
        return reviewAsIs()
    }

    /// 向主機確認評論所屬的對話還是同一個;換了、取消或過期回傳 `false`。
    private func confirmsSession(generation: Int) async -> Bool {
        let latest = await latestSessionID()
        guard generation == reviewGeneration else { return false }
        guard !Task.isCancelled, latest == sessionID else {
            if latest != sessionID { foundSessionReplaced = true }
            isCheckingReview = false
            return false
        }
        return true
    }

    private func message(of comments: [GitReviewComment]) -> String {
        GitReviewMessage.compose(comments, fileOrder: files.map(\.path)) { path, number in
            String(localized: "\(path) (originally line \(number))")
        }
    }

    /// 交給送出流程;`accept` 收下了才清掉評論。評論在這之間改過、或沒收下時回傳 `false`,評論留著。
    public func handOff(_ review: PreparedReview, to accept: (String, String?) -> Bool) -> Bool {
        guard review.comments == comments, !isConversationChanged, accept(review.message, review.sessionID) else { return false }
        comments = []
        return true
    }

    /// 離開畫面或取消:正在進行的確認作廢,評論留著。
    public func cancelReview() {
        reviewGeneration += 1
        reviewCheck?.cancel()
        reviewCheck = nil
        isCheckingReview = false
    }

    /// 帶著評論再開一次變更頁:重新讀取(讀完會把評論對到新的差異)。
    public func reopen() {
        cancelReview()
        phase = .loading
    }

    private func recheck(_ path: String, with set: GitDiffSet) {
        let file = set.files.first { $0.path == path }
        for index in comments.indices where comments[index].path == path {
            switch GitReviewRecheck.verdict(for: comments[index], in: set) {
            case .unchanged(let line), .moved(let line):
                comments[index].line = line
                comments[index].issue = nil
                comments[index].isDecided = false
                if let file, case .hunks(let text) = file.content {
                    comments[index].file = GitReviewFile(kind: file.kind, lines: GitDiffLines.parse(text))
                }
            case .flagged(.unreadable):
                if case .omitted(let reason)? = file?.content {
                    readFailures[path] = DisplayedError(reason.message, category: "GitDiffOmitted", code: "\(reason)")
                }
                if !comments[index].isOutdated { comments[index].issue = .unreadable }
            case .flagged(let issue):
                // 使用者決定過、差異也沒有再變的,不重新擋。
                if !(comments[index].isOutdated && comments[index].flaggedDiff == file) { comments[index].isDecided = false }
                comments[index].issue = issue
                comments[index].flaggedDiff = file
            }
        }
    }

    /// 換上重新讀到的差異;沒有文字(不顯示)時保留原本顯示的內容。
    private func show(_ file: GitFileDiff) {
        if case .hunks = file.content {
        } else if case .lines? = diffs[file.path] {
            return
        }
        diffs[file.path] = Self.fileDiff(file.content)
        if case .lines(let lines) = diffs[file.path], let index = files.firstIndex(where: { $0.path == file.path }) {
            files[index].stats = GitDiffStats(lines)
        }
    }

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func fileDiff(_ content: GitFileDiff.Content) -> FileDiff {
        switch content {
        case .hunks(let text): .lines(GitDiffLines.parse(text))
        case .omitted(let reason): .omitted(reason)
        }
    }
}
