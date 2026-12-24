import Foundation
import PurrdrCore

/// 主機檔案管理(`files.*`,#1137)的記憶體替身:有根目錄、資料夾樹、檔案內容,依游標分頁,範圍外丟 `outOfScope`。
/// 畫面 model 與下載器的測試用;HTTPS 的線上格式由 `HTTPSHostFileManagementTests` 驗證。
public final class FakeHostFileManagement: HostFileManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var _roots: HostFilesRoots
    private var folders: [String: [HostFilesEntry]]
    private var contents: [String: Data]
    private var _version = "v1"
    private var _pageSize: Int
    private var _listCalls: [ListCall] = []
    private var _downloadCalls: [DownloadCall] = []
    private var downloadFailures: [any Error] = []
    private var rootsFailure: (any Error)?
    private var _beforeList: (@Sendable () async -> Void)?

    public struct ListCall: Equatable, Sendable {
        public var path: String
        public var cursor: String?
        public var limit: Int?
    }

    public struct DownloadCall: Equatable, Sendable {
        public var path: String
        public var offset: Int
        public var length: Int
        public var version: String?
    }

    public init(
        roots: [HostFilesRoot] = [HostFilesRoot(path: "/Users/demo", isDefault: true)], folders: [String: [HostFilesEntry]] = [:],
        contents: [String: Data] = [:], pageSize: Int = 200, addCommandExample: String = "purrdr file-roots add /path/to/folder"
    ) {
        _roots = HostFilesRoots(
            roots: roots, addCommandExample: addCommandExample,
            limits: HostFilesLimits(listPageSize: pageSize, downloadChunkBytes: 196_608, textMaximumBytes: 1_048_576, fileMaximumBytes: 2_147_483_648))
        self.folders = folders
        self.contents = contents
        _pageSize = pageSize
    }

    public var listCalls: [ListCall] { lock.withLock { _listCalls } }
    public var downloadCalls: [DownloadCall] { lock.withLock { _downloadCalls } }

    /// 下一次(之後每次)讀根目錄失敗。
    public func failRoots(with error: (any Error)?) { lock.withLock { rootsFailure = error } }
    /// 依序讓下載失敗(用完恢復正常)。
    public func queueDownloadFailures(_ errors: [any Error]) { lock.withLock { downloadFailures = errors } }
    /// 換檔案的版本字串(模擬下載途中被改)。
    public func setVersion(_ version: String) { lock.withLock { _version = version } }
    public func setContents(_ data: Data, at path: String) { lock.withLock { contents[path] = data } }

    /// 每次列清單前先等它(模擬讀取停在半路)。
    public func setBeforeList(_ wait: (@Sendable () async -> Void)?) { lock.withLock { _beforeList = wait } }

    public func filesRoots() async throws -> HostFilesRoots {
        try lock.withLock {
            if let rootsFailure { throw rootsFailure }
            return _roots
        }
    }

    public func filesList(path: String, cursor: String?, limit: Int?) async throws -> HostFilesPage {
        await lock.withLock { _beforeList }?()
        return try lock.withLock {
            _listCalls.append(ListCall(path: path, cursor: cursor, limit: limit))
            guard isInsideRoot(path) else { throw HostFileManagementError.outOfScope }
            guard let entries = folders[path] else { throw HostFileManagementError.notFound }
            let size = min(limit ?? _pageSize, _pageSize)
            let start = cursor.flatMap(Int.init) ?? 0
            let page = Array(entries.dropFirst(start).prefix(size))
            return HostFilesPage(path: path, entries: page, nextCursor: start + page.count < entries.count ? String(start + page.count) : nil)
        }
    }

    public func filesDownload(path: String, offset: Int, length: Int, version: String?) async throws -> HostFilesDownloadChunk {
        try lock.withLock {
            _downloadCalls.append(DownloadCall(path: path, offset: offset, length: length, version: version))
            if !downloadFailures.isEmpty { throw downloadFailures.removeFirst() }
            guard isInsideRoot(path) else { throw HostFileManagementError.outOfScope }
            guard let data = contents[path] else { throw HostFileManagementError.notFound }
            if let version, version != _version { throw HostFileManagementError.versionMismatch }
            let end = min(offset + length, data.count)
            let bytes = offset < data.count ? data.subdata(in: offset..<end) : Data()
            return HostFilesDownloadChunk(path: path, offset: offset, bytes: bytes, size: data.count, version: _version, endOfFile: end >= data.count)
        }
    }

    private func isInsideRoot(_ path: String) -> Bool {
        _roots.roots.contains { path == $0.path || path.hasPrefix($0.path + "/") }
    }
}
