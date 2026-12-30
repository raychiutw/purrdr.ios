import Foundation
import PurrdrCore

/// 上傳到使用者選的資料夾(`folder.upload.start`／`folder.upload.chunk`,主機服務 `welcome.features` 有 `folder_upload`,#783)。
///
/// SSH 主機經橋接的主機服務與 HTTPS 主機共用。offset 與 received 以「傳輸 bytes」計(gzip 時是壓縮後);
/// 收滿回實際寫入的路徑與 `renamed`(同名自動改名,永不覆寫)。錯誤碼對應核心的 `HostFolderError`。
extension HTTPSHostConnection: FolderUploading {
    public func uploadToFolder(_ upload: FolderUpload, payload: Data) async throws -> FolderUploadOutcome {
        try await uploadToFolder(upload, payload: payload, progress: nil)
    }

    public func uploadToFolder(
        _ upload: FolderUpload, payload: Data, progress: (@Sendable (_ sent: Int, _ total: Int) -> Void)?
    ) async throws -> FolderUploadOutcome {
        // 單檔硬上限 1 GiB(主機檔案管理 #1138);直連／中繼的實際上限由呼叫端的 `HostFileTransferPolicy` 先判斷,主機另外也會擋。
        guard upload.originalSize <= HostFileTransferPolicy.absoluteMaximum, payload.count <= HostFileTransferPolicy.absoluteMaximum else {
            throw HostFolderError.tooLarge
        }
        let welcome = try await hostServiceInfo()
        guard welcome.features?.contains("folder_upload") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.folderUpload, installedVersion: welcome.hostServiceVersion)
        }
        do {
            return try await withDeadline(HostCommandDeadline.upload(bytes: payload.count * 4 / 3)) {
                try await self.transferToFolder(upload, payload: payload, progress: progress)
            }
        } catch HerdrError.deadlineExceeded {
            throw HostFolderError.deadlineExceeded
        } catch HostServiceError.connectionLost {
            throw HostFolderError.interrupted
        }
    }

    private func transferToFolder(
        _ upload: FolderUpload, payload: Data, progress: (@Sendable (Int, Int) -> Void)?
    ) async throws -> FolderUploadOutcome {
        let encoding: HostServiceProtocol.FolderUploadEncoding = upload.encoding == .gzip ? .gzip : .identity
        let started = try await exchangeFolderUpload {
            .folderUploadStart(.init(
                requestId: $0, folder: upload.folder, name: upload.name, size: upload.originalSize, encoding: encoding,
                transferSize: upload.transferSize))
        }
        guard case .folderUploadStartResult(let start) = started else { throw HostServiceError.unexpectedResponse }
        var offset = 0
        while true {
            try Task.checkCancellation()
            let end = min(offset + HostServiceProtocol.maximumFileChunk, payload.count)
            let bytes = payload.subdata(in: (payload.startIndex + offset)..<(payload.startIndex + end)).base64EncodedString()
            let chunkOffset = offset
            let reply = try await exchangeFolderUpload {
                .folderUploadChunk(.init(requestId: $0, uploadId: start.uploadId, offset: chunkOffset, bytes: bytes))
            }
            guard case .folderUploadChunkResult(let result) = reply, result.received == end else {
                throw HostServiceError.unexpectedResponse
            }
            progress?(end, payload.count)
            if end == payload.count {
                guard let path = result.path else { throw HostServiceError.unexpectedResponse }
                return FolderUploadOutcome(path: path, renamed: result.renamed ?? false)
            }
            offset = end
        }
    }

    private func exchangeFolderUpload(
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await sendKeepingErrors(make)
        guard case .errorMessage(let message) = reply else { return reply }
        switch message.code {
        case .directoryNotFound: throw HostFolderError.cannotOpen("")
        case .directoryNotAllowed: throw HostFolderError.notAllowed
        case .uploadTooLarge: throw HostFolderError.tooLarge
        // 磁碟滿了、檔案正在使用:與 `files.*` 共用錯誤碼對應(`filesError`)。
        case .filesDiskFull, .filesInUse: throw Self.filesError(message)
        // 開始時是檔名不合格或同時上傳太多;分塊途中是主機端已作廢這個上傳。
        case .invalidMessage: throw HostFolderError.invalidName
        default: throw Self.error(for: message)
        }
    }
}

/// 在場回報(`pane.report_presence`,主機服務 `welcome.features` 有 `pane_presence`,#783):純裝飾,唯讀裝置也能送。
extension HTTPSHostConnection {
    func reportPanePresence(paneID: String, model: String?, seq: UInt64) async throws {
        let welcome = try await hostServiceInfo()
        guard welcome.features?.contains("pane_presence") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.panePresence, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await withDeadline(HostCommandDeadline.standard) {
            try await self.sendKeepingErrors {
                .paneReportPresence(.init(requestId: $0, paneId: paneID, model: model, seq: Int(clamping: seq)))
            }
        }
        switch reply {
        case .paneReportPresenceResult: return
        case .errorMessage(let message): throw Self.error(for: message)
        default: throw HostServiceError.unexpectedResponse
        }
    }
}
