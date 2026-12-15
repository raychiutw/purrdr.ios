import Crypto
import Foundation

/// 下載到快取資料夾的共用規則(聊天取檔 `HostFileDownloader` 與檔案管理 `HostFileManagementDownloader` 共用):
/// 位置 `<路徑雜湊>/<版本雜湊>/<主機上的檔名>`、先寫暫存檔收滿才改名、取消或失敗不留殘檔、新版本下載後刪掉同路徑的舊版本。
struct DownloadCache: Sendable {
    let directory: URL

    func location(of path: String, version: String) -> URL {
        directory
            .appending(path: Self.digest(path), directoryHint: .isDirectory)
            .appending(path: Self.digest(version), directoryHint: .isDirectory)
            .appending(path: Self.fileName(of: path), directoryHint: .notDirectory)
    }

    /// 先寫到暫存檔,`fill` 寫完才改名成 `file`;取消或失敗時刪掉暫存檔(資料夾空了也刪)。成功後刪掉同路徑的其他版本。
    func write(
        to file: URL, path: String, isolation: isolated (any Actor)? = #isolation, fill: (FileHandle) async throws -> Void
    ) async throws {
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appending(path: ".partial-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: partial.path, contents: nil) else { throw CacheError.unwritable }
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
        try await fill(handle)
        try handle.close()
        try FileManager.default.moveItem(at: partial, to: file)
        isComplete = true
        removeOtherVersions(of: path, keeping: folder)
    }

    enum CacheError: Error { case unwritable }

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

    /// 保留主機上的檔名,QuickLook 依副檔名判斷類型、標題也是檔名。
    static func fileName(of path: String) -> String {
        let name = HostPathSyntax.components(path).last.map(String.init) ?? ""
        return name.isEmpty || name == "." || name == ".." ? "file" : name
    }
}
