import Foundation
import PurrdrCore

/// 主機服務優先:SSH 主機的取檔、上傳、git(#757)。
public struct HostServiceFirstFiles: HostFileFetching {
    private let legacy: any HostFileFetching

    public init(hostService: any HostFileFetching, legacy: any HostFileFetching) { self.legacy = legacy }

    public func status(of target: HostFileTarget) async throws -> HostFileStatus { try await legacy.status(of: target) }

    public func read(_ target: HostFileTarget, version: HostFileVersion, offset: Int, length: Int) async throws -> Data {
        try await legacy.read(target, version: version, offset: offset, length: length)
    }
}

public struct HostServiceFirstUploads: HostUploading {
    private let legacy: any HostUploading

    public init(hostService: any HostUploading, legacy: any HostUploading) { self.legacy = legacy }

    public func upload(_ data: Data, named name: HostUploadName) async throws -> String { try await legacy.upload(data, named: name) }
}

public struct HostServiceFirstGit: GitChangesReading {
    private let legacy: any GitChangesReading

    public init(hostService: any GitChangesReading, legacy: any GitChangesReading) { self.legacy = legacy }

    public func gitStatus(cwd: String) async throws -> GitWorkingTreeStatus { try await legacy.gitStatus(cwd: cwd) }

    public func gitDiff(cwd: String, path: String?) async throws -> GitDiffSet { try await legacy.gitDiff(cwd: cwd, path: path) }

    public func gitChanges(cwd: String) async throws -> (status: GitWorkingTreeStatus, diffs: GitDiffSet) {
        try await legacy.gitChanges(cwd: cwd)
    }
}
