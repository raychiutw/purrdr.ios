import Foundation
import PurrdrCore

/// 變更頁(#310)的假 git 讀取：回設定好的變更清單與 diff(或錯誤),`requests` 是收到的請求。
public actor FakeGitChanges: GitChangesReading {
    public enum Request: Sendable, Equatable {
        case status(cwd: String)
        case diff(cwd: String, path: String?)
    }

    private let status: GitWorkingTreeStatus
    /// 全部檔案的 diff(`path` 是 `nil`)。
    private var allDiffs: GitDiffSet
    /// 之後的 diff 讀取丟這個錯誤(清單照常)。
    private var diffFailure: (any Error & Sendable)?
    private var failingPath: String?
    private var isHolding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var arrivals: [CheckedContinuation<Void, Never>] = []
    private let failure: (any Error & Sendable)?
    /// 單檔 diff:路徑 → 結果;沒設定時從 `allDiffs` 取那個檔案。
    private var fileDiffs: [String: GitDiffSet] = [:]
    public private(set) var requests: [Request] = []

    public init(status: GitWorkingTreeStatus, diffs: GitDiffSet) {
        self.status = status
        allDiffs = diffs
        failure = nil
    }

    public init(failing error: any Error & Sendable) {
        status = GitWorkingTreeStatus(branch: nil, files: [])
        allDiffs = GitDiffSet(files: [], truncated: false)
        failure = error
    }

    public func setFileDiff(_ diff: GitDiffSet, for path: String) {
        fileDiffs[path] = diff
    }

    /// Agent 又改了檔案:之後的讀取回這份。
    public func setDiffs(_ diffs: GitDiffSet) {
        allDiffs = diffs
    }

    /// `path` 有值時只讓那個檔案的讀取失敗。
    public func setDiffFailure(_ error: (any Error & Sendable)?, for path: String? = nil) {
        diffFailure = error
        failingPath = path
    }

    /// 之後的 diff 讀取停住,直到 `releaseHeld()`。
    public func holdDiffs() {
        isHolding = true
    }

    /// 等到有讀取停住。
    public func waitForHeld() async {
        if held.isEmpty { await withCheckedContinuation { arrivals.append($0) } }
    }

    public func releaseHeld() {
        isHolding = false
        let waiting = held
        held = []
        for continuation in waiting { continuation.resume() }
    }

    public func gitStatus(cwd: String) async throws -> GitWorkingTreeStatus {
        requests.append(.status(cwd: cwd))
        if let failure { throw failure }
        return status
    }

    public func gitDiff(cwd: String, path: String?) async throws -> GitDiffSet {
        requests.append(.diff(cwd: cwd, path: path))
        if isHolding {
            await withCheckedContinuation { continuation in
                held.append(continuation)
                for arrival in arrivals { arrival.resume() }
                arrivals = []
            }
        }
        if let failure { throw failure }
        if let diffFailure, failingPath == nil || failingPath == path { throw diffFailure }
        guard let path else { return allDiffs }
        if let diff = fileDiffs[path] { return diff }
        return GitDiffSet(files: allDiffs.files.filter { $0.path == path }, truncated: false)
    }
}
