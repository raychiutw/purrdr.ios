import Crypto
import Foundation

/// 主機檔案管理的下載到快取(#1137,給 QuickLook 預覽與之後的分享用):`files.download` 分塊寫進 app 的快取資料夾。
/// 快取位置 `<路徑雜湊>/<版本雜湊>/<主機上的檔名>`(保留副檔名給 QuickLook);同路徑同版本已經下載過就直接用,新版本下載後刪掉舊版本。
/// 先寫暫存檔、收滿才改名;取消或失敗刪掉暫存檔。下載到一半檔案被改(`versionMismatch`)重新下載一次,再不行就丟錯。
public actor HostFilesDownloader {
    /// 預覽的大小上限(與主機取檔的點擊上限相同);超過丟 `HostFileManagementError.tooLarge`,不下載。
    public static let defaultMaximumBytes = HostFileFetchLimits.maximumSize

    private let files: any HostFileManaging
    private let directory: URL
    private var chunkBytes: Int
    private let maximumBytes: Int
    private let usesHostChunkLimit: Bool
    private var hasReadHostLimits = false

    /// - Parameters:
    ///   - directory: 這台主機的快取資料夾(app 用 Caches 底下,系統可清除、不進備份)。
    ///   - chunkBytes: 每次要求的 bytes(主機會再以自己的上限截短)。
    ///   - usesHostChunkLimit: 為 true 時第一次下載前讀一次 `files.roots`,每塊改用主機回報的 `limits.downloadChunkBytes`(讀不到就沿用 `chunkBytes`)。
    public init(
        files: any HostFileManaging, directory: URL, chunkBytes: Int = HostFileFetchLimits.chunkSize,
        maximumBytes: Int = HostFilesDownloader.defaultMaximumBytes, usesHostChunkLimit: Bool = false
    ) {
        self.usesHostChunkLimit = usesHostChunkLimit
        self.files = files
        self.directory = directory
        self.chunkBytes = chunkBytes
        self.maximumBytes = maximumBytes
    }

    /// 下載並回傳本機檔案。
    /// - Parameter progress: 已收到與總共的 bytes(開始前先回報一次 0)。
    public func download(_ path: String, progress: @Sendable (_ received: Int, _ total: Int) -> Void = { _, _ in }) async throws -> URL {
        do {
            return try await attempt(path, progress: progress)
        } catch HostFileManagementError.versionMismatch {
            return try await attempt(path, progress: progress)
        }
    }

    private func attempt(_ path: String, progress: @Sendable (Int, Int) -> Void) async throws -> URL {
        try Task.checkCancellation()
        await adoptHostChunkLimit()
        // 第一塊同時帶回版本與大小:先看上限與快取,再繼續讀。
        let first = try await files.filesDownload(path: path, offset: 0, length: chunkBytes, version: nil)
        guard first.size <= maximumBytes else { throw HostFileManagementError.tooLarge }
        let file = location(of: path, version: first.version)
        if FileManager.default.fileExists(atPath: file.path) { return file }

        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appending(path: ".partial-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: partial.path, contents: nil) else {
            throw HostFileManagementError.other(code: "cache_unwritable", message: "can't create cache file")
        }
        var isComplete = false
        defer {
            if !isComplete {
                try? FileManager.default.removeItem(at: partial)
                if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                    try? FileManager.default.removeItem(at: folder)
                }
            }
        }
        let handle = try FileHandle(forWritingTo: partial)
        defer { try? handle.close() }

        let total = first.size
        var received = 0
        progress(0, total)
        var chunk = first
        while true {
            try Task.checkCancellation()
            try handle.write(contentsOf: chunk.bytes)
            received += chunk.bytes.count
            progress(received, total)
            if chunk.endOfFile || received >= total { break }
            // 主機沒有再給內容卻還沒到檔尾:避免無窮迴圈。
            guard !chunk.bytes.isEmpty else { throw HostFileManagementError.other(code: "download_stalled", message: "host file ended early") }
            chunk = try await files.filesDownload(
                path: path, offset: received, length: min(chunkBytes, total - received), version: first.version)
            guard chunk.version == first.version else { throw HostFileManagementError.versionMismatch }
        }
        try handle.close()
        try FileManager.default.moveItem(at: partial, to: file)
        isComplete = true
        removeOtherVersions(of: path, keeping: folder)
        return file
    }

    /// 下載分塊大小以主機回報的上限為準(app 不寫死);只讀一次,讀不到沿用預設。
    private func adoptHostChunkLimit() async {
        guard usesHostChunkLimit, !hasReadHostLimits else { return }
        hasReadHostLimits = true
        if let limit = try? await files.filesRoots().limits.downloadChunkBytes, limit > 0 { chunkBytes = limit }
    }

    private func location(of path: String, version: String) -> URL {
        directory
            .appending(path: Self.digest(path), directoryHint: .isDirectory)
            .appending(path: Self.digest(version), directoryHint: .isDirectory)
            .appending(path: HostFileDownloader.fileName(of: path), directoryHint: .notDirectory)
    }

    private func removeOtherVersions(of path: String, keeping current: URL) {
        let pathFolder = directory.appending(path: Self.digest(path), directoryHint: .isDirectory)
        let versions = (try? FileManager.default.contentsOfDirectory(at: pathFolder, includingPropertiesForKeys: nil)) ?? []
        for version in versions where version.lastPathComponent != current.lastPathComponent {
            try? FileManager.default.removeItem(at: version)
        }
    }

    /// 快取資料夾名稱:SHA-256 前 16 bytes 的十六進位(路徑可能很長或含不能當檔名的字元)。
    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
