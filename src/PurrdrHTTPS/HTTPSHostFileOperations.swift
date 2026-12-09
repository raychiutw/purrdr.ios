import Foundation
import PurrdrCore

/// 主機檔案管理的寫入類操作(`files.delete`／`rename`／`mkdir`／`move`／`copy`,#1141、ADR-0031):SSH 橋接與 HTTPS、中繼共用。
/// 皆為 `x-write`:唯讀裝置回 `read_only_device`(`HostServiceError.readOnlyDevice`)。批次動作的每項結果都在回應裡,整體錯誤才丟。
extension HTTPSHostConnection: HostFileOperating {
    public func filesDelete(paths: [String], dryRun: Bool) async throws -> [HostFilesItemResult] {
        let reply = try await filesSend { .filesDelete(.init(requestId: $0, paths: paths, dryRun: dryRun ? true : nil)) }
        guard case .filesDeleteResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.results
    }

    public func filesRename(path: String, newName: String) async throws -> String {
        let reply = try await filesSend { .filesRename(.init(requestId: $0, path: path, newName: newName)) }
        guard case .filesRenameResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.newPath
    }

    public func filesMkdir(path: String) async throws -> String {
        let reply = try await filesSend { .filesMkdir(.init(requestId: $0, path: path)) }
        guard case .filesMkdirResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.path
    }

    public func filesMove(paths: [String], destinationDirectory: String) async throws -> [HostFilesItemResult] {
        let reply = try await filesSend { .filesMove(.init(requestId: $0, paths: paths, destinationDirectory: destinationDirectory)) }
        guard case .filesMoveResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.results
    }

    public func filesCopy(paths: [String], destinationDirectory: String) async throws -> [HostFilesItemResult] {
        let reply = try await filesSend { .filesCopy(.init(requestId: $0, paths: paths, destinationDirectory: destinationDirectory)) }
        guard case .filesCopyResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.results
    }
}
