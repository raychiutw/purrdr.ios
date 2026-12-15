import Crypto
import Foundation

struct DownloadCache: Sendable {
    let directory: URL

    func location(of path: String, version: String) -> URL {
        directory
            .appending(path: Self.digest(path), directoryHint: .isDirectory)
            .appending(path: Self.digest(version), directoryHint: .isDirectory)
            .appending(path: Self.fileName(of: path), directoryHint: .notDirectory)
    }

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

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func fileName(of path: String) -> String {
        let name = HostPathSyntax.components(path).last.map(String.init) ?? ""
        return name.isEmpty || name == "." || name == ".." ? "file" : name
    }
}
