import Foundation
import PurrdrCore

/// 主機檔案管理的寫入類操作(`files.delete`／`rename`／`mkdir`／`move`／`copy`,#1141、ADR-0031):SSH 橋接與 HTTPS、中繼共用。
/// 皆為 `x-write`:唯讀裝置回 `read_only_device`(`HostServiceError.readOnlyDevice`)。批次動作的每項結果都在回應裡,整體錯誤才丟。
///
/// 暫用:同 `HTTPSHostFileManagement`,走 `HostServiceSession.requestRaw`(協定型別 vendor 同步後改走型別化的 `request`)。
extension HTTPSHostConnection: HostFileOperating {
    public func filesDelete(paths: [String], dryRun: Bool) async throws -> [HostFilesItemResult] {
        var fields: [String: HostServiceSession.RawField] = ["paths": .strings(paths)]
        if dryRun { fields["dry_run"] = .bool(true) }
        let reply: ItemsReply = try await filesRequest("files.delete", fields)
        return reply.results
    }

    public func filesRename(path: String, newName: String) async throws -> String {
        let reply: RenameReply = try await filesRequest("files.rename", ["path": .string(path), "new_name": .string(newName)])
        return reply.newPath
    }

    public func filesMkdir(path: String) async throws -> String {
        let reply: MkdirReply = try await filesRequest("files.mkdir", ["path": .string(path)])
        return reply.path
    }

    public func filesMove(paths: [String], destinationDirectory: String) async throws -> [HostFilesItemResult] {
        let reply: ItemsReply = try await filesRequest(
            "files.move", ["paths": .strings(paths), "destination_directory": .string(destinationDirectory)])
        return reply.results
    }

    public func filesCopy(paths: [String], destinationDirectory: String) async throws -> [HostFilesItemResult] {
        let reply: ItemsReply = try await filesRequest(
            "files.copy", ["paths": .strings(paths), "destination_directory": .string(destinationDirectory)])
        return reply.results
    }

    private struct ItemsReply: Decodable, Sendable {
        var results: [HostFilesItemResult]
    }

    private struct RenameReply: Decodable, Sendable {
        var path: String
        var newPath: String

        enum CodingKeys: String, CodingKey {
            case path
            case newPath = "new_path"
        }
    }

    private struct MkdirReply: Decodable, Sendable {
        var path: String
    }
}
