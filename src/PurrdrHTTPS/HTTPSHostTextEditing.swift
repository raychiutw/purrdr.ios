import Foundation
import PurrdrCore

/// 主機檔案管理的文字檔編輯(`files.text.read`／`files.text.write`,#1140):SSH 橋接與 HTTPS、中繼共用。
/// 請求與錯誤處理沿用 `filesSend`;`version` 是內容的 SHA-256,不透明、只比對相等,不能與 `files.download` 的版本互比。
extension HTTPSHostConnection: HostTextEditing {
    public func filesTextRead(path: String) async throws -> HostTextFile {
        let reply = try await textSend { .filesTextRead(.init(requestId: $0, path: path)) }
        guard case .filesTextReadResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return HostTextFile(path: result.path, text: result.text, version: result.version, size: result.size)
    }

    public func filesTextWrite(path: String, text: String, expectedVersion: String?) async throws -> HostTextWriteOutcome {
        let reply = try await textSend {
            .filesTextWrite(.init(requestId: $0, path: path, text: text, expectedVersion: expectedVersion))
        }
        guard case .filesTextWriteResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        switch result.status {
        case .written: return .written(version: result.version, size: result.size)
        case .versionMismatch: return .versionMismatch(currentVersion: result.version, size: result.size)
        case .unrecognized: throw HostServiceError.unexpectedResponse
        }
    }

    /// `files_not_utf8` 與 `files_already_exists` 換成文字檔編輯自己的錯誤,其餘照 `filesSend`。
    private func textSend(_ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage) async throws -> HostServiceProtocol.ServerMessage {
        do {
            return try await filesSend(make)
        } catch HostFileManagementError.other(let code, _) where code == "files_not_utf8" {
            throw HostTextError.notUTF8
        } catch HostFileManagementError.other(let code, _) where code == "files_already_exists" {
            throw HostTextError.alreadyExists
        }
    }
}
