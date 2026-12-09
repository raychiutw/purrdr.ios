import Foundation

// 主機檔案管理(spec #1131、ADR-0031)的暫用協定型別,集中在這一個檔案。
//
// 待 vendor 同步後替換:purrdr.host#304 已把 `files.*` 協定定稿,但這個 repo 還沒同步(`HostServiceProtocol.swift` 是 codegen 檔、不能手改)。
// 同步之後 `HostServiceProtocol` 會有 `FilesRoots`、`FilesList`、`FilesDownload` 與對應結果、`FilesLimits`、`FilesRoot`,錯誤碼也會有 `files_*`:
// 那時把這裡的型別換成它們(欄位名與下面的 CodingKeys 一致),`HTTPSHostFileManagement` 改走型別化的 `request`,
// 並刪掉 `HostServiceSession.requestRaw` 與這個檔案。

/// 一個允許的根目錄(`files.roots.result` 的 `roots[]`)。
public struct HostFilesRoot: Sendable, Equatable, Hashable, Codable {
    /// 解析 symlink 後的絕對路徑。
    public var path: String
    /// 預設根目錄(使用者家目錄),不是使用者另外加的。
    public var isDefault: Bool

    public init(path: String, isDefault: Bool) {
        self.path = path
        self.isDefault = isDefault
    }

    enum CodingKeys: String, CodingKey {
        case path
        case isDefault = "is_default"
    }
}

/// 主機端的硬上限(`files.roots.result` 的 `limits`)。
public struct HostFilesLimits: Sendable, Equatable, Codable {
    /// `files.list` 單頁最多幾筆。
    public var listPageSize: Int
    /// `files.download` 單次最多回多少 bytes。
    public var downloadChunkBytes: Int
    /// 文字檔上限(1 MiB)。
    public var textMaximumBytes: Int
    /// 主機端單檔硬上限。
    public var fileMaximumBytes: Int

    public init(listPageSize: Int, downloadChunkBytes: Int, textMaximumBytes: Int, fileMaximumBytes: Int) {
        self.listPageSize = listPageSize
        self.downloadChunkBytes = downloadChunkBytes
        self.textMaximumBytes = textMaximumBytes
        self.fileMaximumBytes = fileMaximumBytes
    }

    enum CodingKeys: String, CodingKey {
        case listPageSize = "list_page_size"
        case downloadChunkBytes = "download_chunk_bytes"
        case textMaximumBytes = "text_maximum_bytes"
        case fileMaximumBytes = "file_maximum_bytes"
    }
}

/// `files.roots` 的結果:允許的根目錄(只看,手機不能改)、可拷貝的設定指令範例、主機上限。
public struct HostFilesRoots: Sendable, Equatable {
    public var roots: [HostFilesRoot]
    /// 一行可拷貝的設定指令範例(原樣顯示,路徑部分是佔位文字)。
    public var addCommandExample: String
    public var limits: HostFilesLimits

    public init(roots: [HostFilesRoot], addCommandExample: String, limits: HostFilesLimits) {
        self.roots = roots
        self.addCommandExample = addCommandExample
        self.limits = limits
    }
}

/// `files.list` 的一個項目(沿用 `DirectoryEntry` 的欄位)。
public struct HostFilesEntry: Sendable, Equatable, Hashable, Codable {
    public var name: String
    public var isDirectory: Bool
    /// 檔案大小(bytes);資料夾省略。
    public var size: Int?
    /// 修改時間(epoch 毫秒);讀不到時省略。
    public var modifiedAt: Int?
    /// 這個項目本身是 symlink;其他欄位是解析後目標的值。
    public var isSymlink: Bool?

    public init(name: String, isDirectory: Bool, size: Int? = nil, modifiedAt: Int? = nil, isSymlink: Bool? = nil) {
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
        self.isSymlink = isSymlink
    }

    enum CodingKeys: String, CodingKey {
        case name, size
        case isDirectory = "is_directory"
        case modifiedAt = "modified_at"
        case isSymlink = "is_symlink"
    }
}

/// `files.list` 的一頁。`nextCursor` 是 `nil` 表示沒有下一頁。
public struct HostFilesPage: Sendable, Equatable {
    public var path: String
    public var entries: [HostFilesEntry]
    public var nextCursor: String?

    public init(path: String, entries: [HostFilesEntry], nextCursor: String? = nil) {
        self.path = path
        self.entries = entries
        self.nextCursor = nextCursor
    }
}

/// `files.download` 的一塊內容。
public struct HostFilesDownloadChunk: Sendable, Equatable {
    public var path: String
    public var offset: Int
    /// 這一塊的原始內容(線上是 base64)。
    public var bytes: Data
    /// 這一塊讀取當下檔案的大小。
    public var size: Int
    /// 不透明的版本字串;第一塊之後每塊都要帶回去。
    public var version: String
    public var endOfFile: Bool

    public init(path: String, offset: Int, bytes: Data, size: Int, version: String, endOfFile: Bool) {
        self.path = path
        self.offset = offset
        self.bytes = bytes
        self.size = size
        self.version = version
        self.endOfFile = endOfFile
    }
}

/// 主機檔案管理的錯誤(主機回的 `files_*` 錯誤碼)。
public enum HostFileManagementError: Error, Equatable, Sendable {
    /// `files_out_of_scope`:路徑不在任何允許的根目錄內。
    case outOfScope
    /// `files_not_found`:不存在,或在排除清單(對外刻意同碼)。
    case notFound
    /// `files_not_directory`:要資料夾但路徑不是。
    case notDirectory
    /// `files_not_file`:要檔案但路徑是資料夾。
    case notFile
    /// `files_version_mismatch`:下載到一半檔案被改了。
    case versionMismatch
    /// `files_too_large`:超過上限(主機的單檔上限或 app 預覽上限)。
    case tooLarge
    /// `files_permission_denied`:作業系統拒絕。
    case permissionDenied
    /// `files_unsupported`:主機服務認得訊息但這個版本還不能執行。
    case unsupported
    /// 其他主機錯誤碼(含之後版本新增的 `files_*`)。
    case other(code: String, message: String)

    /// 主機的錯誤碼對應到的錯誤;不是檔案管理的碼回 `nil`(呼叫端另外處理,例如 `read_only_device`)。
    public init?(code: String, message: String) {
        switch code {
        case "files_out_of_scope": self = .outOfScope
        case "files_not_found": self = .notFound
        case "files_not_directory": self = .notDirectory
        case "files_not_file": self = .notFile
        case "files_version_mismatch": self = .versionMismatch
        case "files_too_large": self = .tooLarge
        case "files_permission_denied": self = .permissionDenied
        case "files_unsupported": self = .unsupported
        default:
            guard code.hasPrefix("files_") else { return nil }
            self = .other(code: code, message: message)
        }
    }
}

/// 主機檔案管理的唯讀操作(列根目錄、列資料夾、分塊下載)。實作是主機服務連線(`HTTPSHostConnection`,SSH 橋接與 HTTPS 共用)。
/// 寫入類操作(刪除、重新命名、新增資料夾、移動、複製、文字編輯)由後面的票加進來。
public protocol HostFileManaging: Sendable {
    /// 允許的根目錄清單、設定指令範例與主機上限。
    func filesRoots() async throws -> HostFilesRoots
    /// 列出允許根目錄內一個資料夾的一頁項目。`cursor` 省略是第一頁;`limit` 省略用主機上限。
    func filesList(path: String, cursor: String?, limit: Int?) async throws -> HostFilesPage
    /// 下載檔案的一塊。第一塊(`offset` 為 0)不帶 `version`,之後每塊帶上一塊回報的版本。
    func filesDownload(path: String, offset: Int, length: Int, version: String?) async throws -> HostFilesDownloadChunk
}

// MARK: - 寫入類(#1141:刪除、重新命名、新增資料夾、移動、複製)

/// 批次動作(`files.delete`、`files.move`、`files.copy`)一個項目的結果,順序同請求。
public struct HostFilesItemResult: Sendable, Equatable, Codable {
    /// 原樣回傳請求的路徑。
    public var path: String
    public var ok: Bool
    /// `ok` 為 false 時的失敗原因(`files_*` 之一的穩定字串)。
    public var errorCode: String?
    /// 只有 move／copy 成功時有:實際落地的路徑。
    public var destinationPath: String?
    /// 只有 `files.delete` 的 `dry_run` 有:這一項底下的檔案數。
    public var files: Int?
    /// 只有 `files.delete` 的 `dry_run` 有:這一項底下的資料夾數。
    public var directories: Int?

    public init(path: String, ok: Bool, errorCode: String? = nil, destinationPath: String? = nil, files: Int? = nil, directories: Int? = nil) {
        self.path = path
        self.ok = ok
        self.errorCode = errorCode
        self.destinationPath = destinationPath
        self.files = files
        self.directories = directories
    }

    enum CodingKeys: String, CodingKey {
        case path, ok, files, directories
        case errorCode = "error_code"
        case destinationPath = "destination_path"
    }
}
