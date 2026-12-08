import Foundation

/// 一次檔案上傳的參數(`folder.upload.start`)。
public struct FolderUpload: Sendable, Equatable {
    /// 目的資料夾(絕對路徑)。
    public var folder: String
    public var name: String
    /// 原始大小：主機最後寫入的檔案大小。
    public var originalSize: Int
    public var encoding: UploadTransferEncoding
    /// 傳輸 bytes 數(identity 時同原始大小)。
    public var transferSize: Int

    public init(folder: String, name: String, originalSize: Int, encoding: UploadTransferEncoding, transferSize: Int) {
        self.folder = folder
        self.name = name
        self.originalSize = originalSize
        self.encoding = encoding
        self.transferSize = transferSize
    }
}

/// 上傳完成:主機實際寫入的絕對路徑;同名檔案已存在時主機自動改名(`renamed`),永不覆寫。
public struct FolderUploadOutcome: Sendable, Equatable {
    public var path: String
    public var renamed: Bool

    public init(path: String, renamed: Bool) {
        self.path = path
        self.renamed = renamed
    }
}

/// 把傳輸 bytes 上傳到主機的資料夾(主機服務的 `folder.upload.*`,#783)。
public protocol FolderUploading: Sendable {
    func uploadToFolder(_ upload: FolderUpload, payload: Data) async throws -> FolderUploadOutcome
    /// 同上,每送完一塊回報「已送出的傳輸 bytes」與「傳輸 bytes 總數」(#1138 的上傳進度)。預設不回報、直接呼叫上面那個。
    func uploadToFolder(
        _ upload: FolderUpload, payload: Data, progress: (@Sendable (_ sent: Int, _ total: Int) -> Void)?
    ) async throws -> FolderUploadOutcome
}

extension FolderUploading {
    public func uploadToFolder(
        _ upload: FolderUpload, payload: Data, progress: (@Sendable (_ sent: Int, _ total: Int) -> Void)?
    ) async throws -> FolderUploadOutcome {
        try await uploadToFolder(upload, payload: payload)
    }
}

/// 上傳檔案到主機的資料夾(行為規格 F13):大小與檔名先在 app 端檢查,壓得小的一般檔案以 gzip 傳輸(`UploadTransfer.prepare`)。
public struct HostFolders: Sendable {
    /// 每檔上限 25 MB(十進位,與 iOS 顯示的檔案大小一致)。
    public static let maximumUploadSize = 25_000_000

    let transport: any FolderUploading
    let deflate: (any RawDeflate)?
    let maximumSize: Int

    /// - Parameters:
    ///   - deflate: 有的話，一般檔案壓得小時以 gzip 傳輸。
    ///   - maximumSize: 單檔上限(原始大小);預設 25 MB。主機檔案管理(#1138)的上傳傳 `HostFileTransferPolicy.absoluteMaximum`,
    ///     實際的直連／中繼上限與提示由 `HostFileTransferPolicy.evaluate` 在呼叫前判斷。
    public init(transport: any FolderUploading, deflate: (any RawDeflate)? = nil, maximumSize: Int = HostFolders.maximumUploadSize) {
        self.transport = transport
        self.deflate = deflate
        self.maximumSize = maximumSize
    }

    /// 上傳到 `folder`(絕對路徑),回傳主機實際寫入的路徑;同名時主機自動改名。
    /// - Parameter progress: 已送出與總共的傳輸 bytes(開始前先回報一次 0)。
    public func upload(
        _ data: Data, named name: String, to folder: String, progress: (@Sendable (_ sent: Int, _ total: Int) -> Void)? = nil
    ) async throws -> FolderUploadOutcome {
        guard data.count <= maximumSize else { throw HostFolderError.tooLarge }
        guard Self.isValidName(name) else { throw HostFolderError.invalidName }
        guard HostPathSyntax.isAbsolute(folder) else { throw HostFolderError.cannotOpen(folder) }
        let transfer = UploadTransfer.prepare(data, named: name, deflate: deflate)
        let upload = FolderUpload(
            folder: folder, name: name, originalSize: data.count, encoding: transfer.encoding, transferSize: transfer.payload.count)
        progress?(0, transfer.payload.count)
        let outcome = try await transport.uploadToFolder(upload, payload: transfer.payload, progress: progress)
        guard HostPathSyntax.isAbsolute(outcome.path) else { throw HostFolderError.unexpectedPath(outcome.path) }
        return outcome
    }

    /// 檔名不可為空、`.`、`..`,不可含 `/`、NUL;也不可含換行。
    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains { $0 == "/" || $0 == "\u{0}" || $0.isNewline }
    }
}

/// 在場回報(`pane.report_presence`)的序號:herdr 忽略不大於上次的 seq(即使過了 TTL),所以以時鐘起算並保持嚴格遞增
/// (時鐘倒退或同一毫秒連送也一樣)。每個回報者(聊天)一個實例。
public struct PresenceSequence: Sendable {
    private var last: UInt64 = 0

    public init() {}

    public mutating func next(nowMilliseconds: UInt64) -> UInt64 {
        let value = max(last + 1, nowMilliseconds)
        last = value
        return value
    }
}
