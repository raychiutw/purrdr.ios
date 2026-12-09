import Foundation
import PurrdrCore

/// 主機檔案管理的文字檔編輯(`files.text.read`／`files.text.write`,#1140):SSH 橋接與 HTTPS、中繼共用。
/// 暫用原始 JSON 路徑(見 `HostFilesTemporaryProtocol.swift`),請求與錯誤處理沿用 `filesRequest`。
extension HTTPSHostConnection: HostTextEditing {
    public func filesTextRead(path: String) async throws -> HostTextFile {
        let reply: TextReadReply = try await textRequest("files.text.read", ["path": .string(path)])
        return HostTextFile(path: reply.path, text: reply.text, version: reply.version, size: reply.size)
    }

    public func filesTextWrite(path: String, text: String, expectedVersion: String?) async throws -> HostTextWriteOutcome {
        var fields: [String: HostServiceSession.RawField] = ["path": .string(path), "text": .string(text)]
        if let expectedVersion { fields["expected_version"] = .string(expectedVersion) }
        let reply: TextWriteReply = try await textRequest("files.text.write", fields)
        switch reply.status {
        case "written": return .written(version: reply.version, size: reply.size)
        case "version_mismatch": return .versionMismatch(currentVersion: reply.version, size: reply.size)
        default: throw HostServiceError.unexpectedResponse
        }
    }

    /// `files_not_utf8` 與 `files_already_exists` 換成文字檔編輯自己的錯誤,其餘照 `filesRequest`。
    private func textRequest<Reply: Decodable & Sendable>(
        _ type: String, _ fields: [String: HostServiceSession.RawField]
    ) async throws -> Reply {
        do {
            return try await filesRequest(type, fields)
        } catch HostFileManagementError.other(let code, _) where code == "files_not_utf8" {
            throw HostTextError.notUTF8
        } catch HostFileManagementError.other(let code, _) where code == "files_already_exists" {
            throw HostTextError.alreadyExists
        }
    }

    private struct TextReadReply: Decodable, Sendable {
        var path: String
        var text: String
        var version: String
        var size: Int
    }

    private struct TextWriteReply: Decodable, Sendable {
        var path: String
        var status: String
        var version: String
        var size: Int
    }
}
