import Foundation
import PurrdrCore

/// 取檔、上傳、git 共用的退回判斷(#757):主機服務沒裝、太舊或沒配對就改走舊的 SSH 腳本，且之後都走舊路徑(版本字串不混用)。
public actor HostServiceFallbackGate {
    private var usesLegacy = false

    public init() {}

    /// 這些錯誤代表「主機服務暫時不能用」;權杖被撤銷、唯讀、斷線等照實回報。
    static func shouldFallBack(_ error: any Error) -> Bool {
        if let fetchError = error as? HostFileFetchError { return fetchError == .unsupported }
        if let bridgeError = error as? HostServiceBridgeError { return bridgeError == .notInstalled || bridgeError == .updateRequired }
        switch error as? HostServiceError {
        case .notPaired, .hostServiceUpdateRequired: return true
        default: return false
        }
    }

    func run<Value: Sendable>(
        hostService: @Sendable () async throws -> Value, legacy: @Sendable () async throws -> Value
    ) async throws -> Value {
        if usesLegacy { return try await legacy() }
        do {
            return try await hostService()
        } catch {
            guard Self.shouldFallBack(error) else { throw error }
            usesLegacy = true
            return try await legacy()
        }
    }
}

/// 主機服務優先的取檔(#757)。
public struct HostServiceFirstFiles: HostFileFetching {
    private let hostService: any HostFileFetching
    private let legacy: any HostFileFetching
    private let gate: HostServiceFallbackGate

    public init(hostService: any HostFileFetching, legacy: any HostFileFetching, gate: HostServiceFallbackGate = HostServiceFallbackGate()) {
        self.hostService = hostService
        self.legacy = legacy
        self.gate = gate
    }

    public func status(of target: HostFileTarget) async throws -> HostFileStatus {
        try await gate.run(hostService: { try await hostService.status(of: target) }, legacy: { try await legacy.status(of: target) })
    }

    public func read(_ target: HostFileTarget, version: HostFileVersion, offset: Int, length: Int) async throws -> Data {
        try await gate.run(
            hostService: { try await hostService.read(target, version: version, offset: offset, length: length) },
            legacy: { try await legacy.read(target, version: version, offset: offset, length: length) })
    }
}

/// 主機服務優先的上傳(#757)。
public struct HostServiceFirstUploads: HostUploading {
    private let hostService: any HostUploading
    private let legacy: any HostUploading
    private let gate: HostServiceFallbackGate

    public init(hostService: any HostUploading, legacy: any HostUploading, gate: HostServiceFallbackGate = HostServiceFallbackGate()) {
        self.hostService = hostService
        self.legacy = legacy
        self.gate = gate
    }

    public func upload(_ data: Data, named name: HostUploadName) async throws -> String {
        try await gate.run(hostService: { try await hostService.upload(data, named: name) }, legacy: { try await legacy.upload(data, named: name) })
    }

    public func upload(_ source: HostUploadSource, named name: HostUploadName, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        try await gate.run(
            hostService: { try await hostService.upload(source, named: name, progress: progress) },
            legacy: { try await legacy.upload(source, named: name, progress: progress) })
    }
}

/// 主機服務優先的 git 變更頁(#757)。
public struct HostServiceFirstGit: GitChangesReading {
    private let hostService: any GitChangesReading
    private let legacy: any GitChangesReading
    private let gate: HostServiceFallbackGate

    public init(hostService: any GitChangesReading, legacy: any GitChangesReading, gate: HostServiceFallbackGate = HostServiceFallbackGate()) {
        self.hostService = hostService
        self.legacy = legacy
        self.gate = gate
    }

    public func gitStatus(cwd: String) async throws -> GitWorkingTreeStatus {
        try await gate.run(hostService: { try await hostService.gitStatus(cwd: cwd) }, legacy: { try await legacy.gitStatus(cwd: cwd) })
    }

    public func gitDiff(cwd: String, path: String?) async throws -> GitDiffSet {
        try await gate.run(hostService: { try await hostService.gitDiff(cwd: cwd, path: path) }, legacy: { try await legacy.gitDiff(cwd: cwd, path: path) })
    }

    public func gitChanges(cwd: String) async throws -> (status: GitWorkingTreeStatus, diffs: GitDiffSet) {
        let changes = try await gate.run(
            hostService: { try await Self.pack(hostService.gitChanges(cwd: cwd)) }, legacy: { try await Self.pack(legacy.gitChanges(cwd: cwd)) })
        return (changes.status, changes.diffs)
    }

    private struct Changes: Sendable {
        var status: GitWorkingTreeStatus
        var diffs: GitDiffSet
    }

    private static func pack(_ changes: (status: GitWorkingTreeStatus, diffs: GitDiffSet)) -> Changes {
        Changes(status: changes.status, diffs: changes.diffs)
    }
}
