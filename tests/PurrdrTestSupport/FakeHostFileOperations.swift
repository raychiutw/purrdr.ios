import Foundation
import PurrdrCore

/// 主機檔案管理寫入類操作(`files.delete` 等,#1141)的記憶體替身:記錄呼叫、依規則回逐項結果。
/// 預設全部成功;`failItems` 指定某些路徑失敗(回對應的 `files_*` 碼),`failWhole` 讓整個操作丟錯(例如唯讀裝置)。
public final class FakeHostFileOperations: HostFileOperating, @unchecked Sendable {
    public enum Call: Equatable, Sendable {
        case delete(paths: [String], dryRun: Bool)
        case rename(path: String, newName: String)
        case mkdir(path: String)
        case move(paths: [String], destination: String)
        case copy(paths: [String], destination: String)
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    private var failures: [String: String] = [:]
    private var wholeFailure: (any Error)?
    private var counts: [String: (files: Int, directories: Int)] = [:]

    public init() {}

    public var calls: [Call] { lock.withLock { _calls } }

    /// 這些路徑的項目失敗,回指定的錯誤碼。
    public func failItems(_ failures: [String: String]) { lock.withLock { self.failures = failures } }
    /// 之後每個操作都整個失敗(`nil` 恢復)。
    public func failWhole(with error: (any Error)?) { lock.withLock { wholeFailure = error } }
    /// `dry_run` 時某個資料夾底下的檔案與資料夾數。
    public func setCount(of path: String, files: Int, directories: Int) { lock.withLock { counts[path] = (files, directories) } }

    private func record(_ call: Call) throws {
        try lock.withLock {
            _calls.append(call)
            if let wholeFailure { throw wholeFailure }
        }
    }

    private func items(_ paths: [String], destination: String? = nil, dryRun: Bool = false) -> [HostFilesItemResult] {
        lock.withLock {
            paths.map { path in
                if let code = failures[path] { return HostFilesItemResult(path: path, ok: false, errorCode: HostServiceProtocol.ErrorCode(rawValue: code)) }
                let name = path.split(separator: "/").last.map(String.init) ?? path
                let count = counts[path]
                return HostFilesItemResult(
                    path: path, ok: true, destinationPath: destination.map { "\($0)/\(name)" },
                    files: dryRun ? (count?.files ?? 1) : nil, directories: dryRun ? (count?.directories ?? 0) : nil)
            }
        }
    }

    public func filesDelete(paths: [String], dryRun: Bool) async throws -> [HostFilesItemResult] {
        try record(.delete(paths: paths, dryRun: dryRun))
        return items(paths, dryRun: dryRun)
    }

    public func filesRename(path: String, newName: String) async throws -> String {
        try record(.rename(path: path, newName: newName))
        if let code = lock.withLock({ failures[path] }) { throw HostFileManagementError(code: code, message: "")! }
        return (path.split(separator: "/").dropLast().map(String.init).reduce("") { $0 + "/" + $1 }) + "/" + newName
    }

    public func filesMkdir(path: String) async throws -> String {
        try record(.mkdir(path: path))
        if let code = lock.withLock({ failures[path] }) { throw HostFileManagementError(code: code, message: "")! }
        return path
    }

    public func filesMove(paths: [String], destinationDirectory: String) async throws -> [HostFilesItemResult] {
        try record(.move(paths: paths, destination: destinationDirectory))
        return items(paths, destination: destinationDirectory)
    }

    public func filesCopy(paths: [String], destinationDirectory: String) async throws -> [HostFilesItemResult] {
        try record(.copy(paths: paths, destination: destinationDirectory))
        return items(paths, destination: destinationDirectory)
    }
}
