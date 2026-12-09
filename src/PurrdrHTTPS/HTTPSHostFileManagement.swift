import Foundation
import PurrdrCore

/// 主機檔案管理的唯讀操作(`files.roots`、`files.list`、`files.download`,#1137、ADR-0031):SSH 橋接與 HTTPS、中繼共用。
/// 主機服務沒宣告 `file_management` 時不會走到這裡(閘門 `FileManagementGate` 先擋);更舊的主機回 `invalid_message`,這裡換成需要更新。
extension HTTPSHostConnection: HostFileManaging {
    public func filesRoots() async throws -> HostFilesRoots {
        let reply = try await filesSend { .filesRoots(.init(requestId: $0)) }
        guard case .filesRootsResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return HostFilesRoots(roots: result.roots, addCommandExample: result.addCommandExample, limits: result.limits)
    }

    public func filesList(path: String, cursor: String?, limit: Int?) async throws -> HostFilesPage {
        let reply = try await filesSend { .filesList(.init(requestId: $0, path: path, cursor: cursor, limit: limit)) }
        guard case .filesListResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return HostFilesPage(path: result.path, entries: result.entries, nextCursor: result.nextCursor)
    }

    public func filesDownload(path: String, offset: Int, length: Int, version: String?) async throws -> HostFilesDownloadChunk {
        let reply = try await filesSend(deadline: HostCommandDeadline.transfer(bytes: length * 4 / 3)) {
            .filesDownload(.init(requestId: $0, path: path, offset: offset, length: length, version: version))
        }
        guard case .filesDownloadResult(let result) = reply, let bytes = Data(base64Encoded: result.bytes) else {
            throw HostServiceError.unexpectedResponse
        }
        return HostFilesDownloadChunk(
            path: result.path, offset: result.offset, bytes: bytes, size: result.size, version: result.version, endOfFile: result.endOfFile)
    }

    // MARK: - 內部

    /// 送出 `files.*` 請求;主機的錯誤訊息換成 app 的錯誤(`filesError`)。
    func filesSend(
        deadline: Duration = HostCommandDeadline.standard,
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await withDeadline(deadline) { try await self.sendKeepingErrors(make) }
        if case .errorMessage(let message) = reply { throw Self.filesError(message) }
        return reply
    }

    /// 主機的錯誤碼換成 app 的錯誤:`files_*` 是 `HostFileManagementError`;唯讀裝置與權杖被拒沿用 `HostServiceError`;
    /// 更舊的主機服務不認得 `files.*`,回 `invalid_message`,換成需要更新(不當成路徑錯誤)。
    static func filesError(_ message: HostServiceProtocol.ErrorMessage) -> any Error {
        if let failure = HostFileManagementError(code: message.code, message: message.message) { return failure }
        switch message.code {
        case .readOnlyDevice: return HostServiceError.readOnlyDevice
        case .deviceTokenInvalid: return HostServiceError.deviceTokenInvalid
        case .deviceTokenRevoked: return HostServiceError.deviceTokenRevoked
        case .invalidMessage: return HostServiceError.unsupported("files")
        default: return HostFileManagementError.other(code: message.code.rawValue, message: message.message)
        }
    }
}
