import Foundation
import PurrdrCore

#if os(macOS)

/// 模擬主機上的檔案與主機腳本的輸出(流量守門，#697):不開真的 shell，依腳本的輸出格式從記憶體裡的檔案組出回應。
///
/// 腳本本身的正確性由 `LocalShellHost` 實跑的測試負責(`TranscriptCommandTests`、`HostFileScriptTests` 等);
/// 這裡只要「回應的種類與大小」和真腳本一致，流量守門才數得準。格式依 `TranscriptCommand`、`TranscriptFollowProtocol`、
/// `HostFileScript` 的說明：每行 `原始長度 TAB 剝除圖片後的行`、`appended <大小> <版本>` … `end <游標> <錨點>`、`purrdr-files 1` … `end`。
final class SimulatedHostFiles: @unchecked Sendable {
    /// 腳本看到的家目錄。
    static let home = "/Users/demo"

    private let lock = NSLock()
    private var files: [String: (data: Data, mtime: Int)] = [:]
    private let seconds: @Sendable () -> Int

    /// - Parameter seconds: 檔案的修改時間(模擬時間的秒數)。
    init(seconds: @escaping @Sendable () -> Int) { self.seconds = seconds }

    func write(_ data: Data, to relativePath: String) {
        let now = seconds()
        lock.withLock { files[relativePath] = (data, now) }
    }

    func append(_ data: Data, to relativePath: String) {
        let now = seconds()
        lock.withLock { files[relativePath] = ((files[relativePath]?.data ?? Data()) + data, now) }
    }

    func file(_ relativePath: String) -> (data: Data, mtime: Int)? { lock.withLock { files[relativePath] } }

    var paths: [String] { lock.withLock { Array(files.keys) } }

    static func relative(_ absolute: String) -> String { absolute.hasPrefix(home + "/") ? String(absolute.dropFirst(home.count + 1)) : absolute }

    // MARK: - 共用計算

    /// 版本「修改時間秒數-大小」。
    static func stamp(_ file: (data: Data, mtime: Int)) -> String { "\(file.mtime)-\(file.data.count)" }

    /// 游標前最多 64 bytes 的檢查碼(腳本用 `cksum`;這裡只要同內容同值)。游標 ≤ 0 是 `0`。
    static func anchor(_ data: Data, at offset: Int) -> String {
        guard offset > 0 else { return "0" }
        let slice = data[max(0, offset - 64)..<min(offset, data.count)]
        return String(slice.reduce(UInt32(5381)) { ($0 &* 33) &+ UInt32($1) })
    }

    /// 檔案內容的檢查碼，格式同主機檔案腳本的版本(`<檢查碼>:<大小>`)。
    static func checksum(_ data: Data) -> String {
        "\(data.reduce(UInt32(5381)) { ($0 &* 33) &+ UInt32($1) }):\(data.count)"
    }

    // MARK: - 主機檔案

    /// 長駐讀取的一則請求「路徑 已知版本 [路徑 已知版本…]」。
    func hostFilesReply(request: String) -> Data {
        let fields = request.split(separator: " ").map(String.init)
        let pairs = stride(from: 0, to: fields.count - 1, by: 2).map { (HostPath(fields[$0]), fields[$0 + 1]) }
        var known: [HostPath: HostFileVersion] = [:]
        for (path, version) in pairs where version != HostFileScript.unknownVersion { known[path] = HostFileVersion(checksum: version) }
        let states: [HostFileState] = pairs.map { path, _ in
            guard let file = file(path.relative) else { return .missing }
            return .file(file.data, version: HostFileVersion(checksum: Self.checksum(file.data)))
        }
        return HostFileRequest.readIfChangedOutput(user: "demo", paths: pairs.map(\.0), files: states, known: known) + Data("end\n".utf8)
    }

    /// 找資料夾裡最新的檔案(`HostFiles.newest`)。
    func newest(directory: HostPath, prefix: String, suffix: String) -> Data {
        let match = paths
            .filter { $0.hasPrefix(directory.relative + "/" + prefix) && $0.hasSuffix(suffix) }
            .max { (file($0)?.mtime ?? 0) < (file($1)?.mtime ?? 0) }
        return HostFileRequest.newestOutput(match.map { HostPath($0) })
    }
}

#endif
