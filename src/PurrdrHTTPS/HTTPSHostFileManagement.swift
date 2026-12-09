import Foundation
import PurrdrCore

/// 主機檔案管理的唯讀操作(`files.roots`、`files.list`、`files.download`,#1137、ADR-0031):SSH 橋接與 HTTPS、中繼共用。
/// 主機服務沒宣告 `file_management` 時不會走到這裡(閘門 `FileManagementGate` 先擋);更舊的主機回 `invalid_message`,這裡換成需要更新。
///
/// 暫用:協定型別還沒 vendor 同步進來(見 `HostFilesTemporaryProtocol.swift`),所以走 `HostServiceSession.requestRaw`、自己解 JSON。
extension HTTPSHostConnection: HostFileManaging {
    public func filesRoots() async throws -> HostFilesRoots {
        let reply: RootsReply = try await filesRequest("files.roots", [:])
        return HostFilesRoots(roots: reply.roots, addCommandExample: reply.addCommandExample, limits: reply.limits)
    }

    public func filesList(path: String, cursor: String?, limit: Int?) async throws -> HostFilesPage {
        var fields: [String: HostServiceSession.RawField] = ["path": .string(path)]
        if let cursor { fields["cursor"] = .string(cursor) }
        if let limit { fields["limit"] = .int(limit) }
        let reply: ListReply = try await filesRequest("files.list", fields)
        return HostFilesPage(path: reply.path, entries: reply.entries, nextCursor: reply.nextCursor)
    }

    public func filesDownload(path: String, offset: Int, length: Int, version: String?) async throws -> HostFilesDownloadChunk {
        var fields: [String: HostServiceSession.RawField] = ["path": .string(path), "offset": .int(offset), "length": .int(length)]
        if let version { fields["version"] = .string(version) }
        let reply: DownloadReply = try await filesRequest("files.download", fields)
        guard let bytes = Data(base64Encoded: reply.bytes) else { throw HostServiceError.unexpectedResponse }
        return HostFilesDownloadChunk(
            path: reply.path, offset: reply.offset, bytes: bytes, size: reply.size, version: reply.version, endOfFile: reply.endOfFile)
    }

    // MARK: - 內部

    func filesRequest<Reply: Decodable & Sendable>(
        _ type: String, _ fields: [String: HostServiceSession.RawField]
    ) async throws -> Reply {
        let session = try await liveSession()
        let data: Data
        do {
            data = try await withDeadline(HostCommandDeadline.standard) { try await session.requestRaw(type: type, fields: fields) }
        } catch {
            // 連線結束或逾時:與型別化的請求一樣,讓下一次操作重連。
            noteEnding(error, of: session)
            throw error
        }
        let envelope: Envelope
        do {
            envelope = try JSONDecoder().decode(Envelope.self, from: data)
        } catch {
            throw HostServiceError.unexpectedResponse
        }
        if envelope.type == "error" {
            let failure = Self.filesError(code: envelope.code ?? "", message: envelope.message ?? "")
            if let rejected = failure as? HostServiceError, rejected.requiresPairing { noteEnding(failure, of: session) }
            throw failure
        }
        guard envelope.type == "\(type).result" else { throw HostServiceError.unexpectedResponse }
        do {
            return try JSONDecoder().decode(Reply.self, from: data)
        } catch {
            throw HostServiceError.unexpectedResponse
        }
    }

    /// 主機的錯誤碼換成 app 的錯誤:`files_*` 是 `HostFileManagementError`;唯讀裝置與權杖被拒沿用 `HostServiceError`;
    /// 更舊的主機服務不認得 `files.*`,回 `invalid_message`,換成需要更新(不當成路徑錯誤)。
    static func filesError(code: String, message: String) -> any Error {
        if let failure = HostFileManagementError(code: code, message: message) { return failure }
        switch code {
        case "read_only_device": return HostServiceError.readOnlyDevice
        case "device_token_invalid": return HostServiceError.deviceTokenInvalid
        case "device_token_revoked": return HostServiceError.deviceTokenRevoked
        case "invalid_message": return HostServiceError.unsupported("files")
        default: return HostFileManagementError.other(code: code, message: message)
        }
    }

    private struct Envelope: Decodable {
        var type: String
        var code: String?
        var message: String?
    }

    private struct RootsReply: Decodable, Sendable {
        var roots: [HostFilesRoot]
        var addCommandExample: String
        var limits: HostFilesLimits

        enum CodingKeys: String, CodingKey {
            case roots, limits
            case addCommandExample = "add_command_example"
        }
    }

    private struct ListReply: Decodable, Sendable {
        var path: String
        var entries: [HostFilesEntry]
        var nextCursor: String?

        enum CodingKeys: String, CodingKey {
            case path, entries
            case nextCursor = "next_cursor"
        }
    }

    private struct DownloadReply: Decodable, Sendable {
        var path: String
        var offset: Int
        var bytes: String
        var size: Int
        var version: String
        var endOfFile: Bool

        enum CodingKeys: String, CodingKey {
            case path, offset, bytes, size, version
            case endOfFile = "end_of_file"
        }
    }
}
