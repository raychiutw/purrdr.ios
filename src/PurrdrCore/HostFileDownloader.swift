import Foundation

/// 點開非圖片檔案(#228):經主機取檔下載到 app 的快取資料夾，給 QuickLook 與分享用。
/// 快取鍵是「路徑 + 版本」(資料夾 `<路徑雜湊>/<版本雜湊>/<檔名>`),版本沒變只查狀態;Agent 覆寫後換新資料夾、刪掉舊版本。
public actor HostFileDownloader {
    public enum Outcome: Sendable, Equatable {
        case downloaded(URL, version: HostFileVersion)
        /// 超過點擊開啟的上限(`HostFileFetchLimits.maximumSize`)是 `.tooLarge`。
        case unavailable(HostFileProblem)
    }

    private let fetcher: any HostFileFetching
    private let cache: DownloadCache

    /// - Parameter directory: 這台主機的快取資料夾(app 用 Caches 底下，系統可清除、不進備份)。
    public init(fetcher: any HostFileFetching, directory: URL) {
        self.fetcher = fetcher
        self.cache = DownloadCache(directory: directory)
    }

    /// - Parameter progress: 已收到與總共的 bytes;開始讀之前先回報一次 0。
    public func download(
        _ path: String, scope: HostFileAccessScope, progress: @Sendable (_ received: Int, _ total: Int) -> Void = { _, _ in }
    ) async -> Outcome {
        let attempt = await HostFileFetchAttempt.run(path, scope: scope, fetcher: fetcher) { target, version, size -> Outcome in
            guard size <= HostFileFetchLimits.maximumSize else { throw HostFileProblem.tooLarge(size: size) }
            let file = cache.location(of: path, version: version.checksum)
            if FileManager.default.fileExists(atPath: file.path) { return .downloaded(file, version: version) }
            try await write(target, version: version, size: size, to: file, path: path, progress: progress)
            return .downloaded(file, version: version)
        }
        switch attempt {
        case .success(let outcome): return outcome
        case .failure(let problem): return .unavailable(problem)
        }
    }

    /// 先寫到暫存檔，讀完才改名;取消或失敗時刪掉，不留半個檔案。
    private func write(
        _ target: HostFileTarget, version: HostFileVersion, size: Int, to file: URL, path: String, progress: @Sendable (Int, Int) -> Void
    ) async throws {
        do {
            try await cache.write(to: file, path: path) { handle in
                var received = 0
                progress(0, size)
                while received < size {
                    try Task.checkCancellation()
                    let chunk = try await fetcher.read(target, version: version, offset: received, length: min(HostFileFetchLimits.chunkSize, size - received))
                    try Task.checkCancellation()
                    guard !chunk.isEmpty else { throw HostFileProblem.failed("host file ended early") }
                    try handle.write(contentsOf: chunk)
                    received += chunk.count
                    progress(received, size)
                }
            }
        } catch DownloadCache.CacheError.unwritable {
            throw HostFileFetchError.failed("can't create cache file")
        }
    }

    static func fileName(of path: String) -> String { DownloadCache.fileName(of: path) }
}
