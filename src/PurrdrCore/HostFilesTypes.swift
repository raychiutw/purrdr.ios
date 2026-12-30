import Foundation

// 主機檔案管理(spec #1131、ADR-0031)的型別。協定訊息與欄位型別來自 vendor 同步的 `HostServiceProtocol`(codegen,purrdr.host#310):
// 這裡用 typealias 沿用 app 原本的名稱,其餘(整理過的結果、錯誤)是 app 自己的領域型別。

/// 一個允許的根目錄(`files.roots.result` 的 `roots[]`):解析 symlink 後的絕對路徑,`isDefault` 是預設根目錄(使用者家目錄)。
public typealias HostFilesRoot = HostServiceProtocol.FilesRoot
/// 主機端的上限(`files.roots.result` 的 `limits`:單頁筆數、下載單塊、文字檔、單檔硬上限)。數值以主機回報為準,app 不寫死。
public typealias HostFilesLimits = HostServiceProtocol.FilesLimits
/// `files.list` 的一個項目(與 `directory.list` 共用 `DirectoryEntry`)。
public typealias HostFilesEntry = HostServiceProtocol.DirectoryEntry
/// 批次動作(`files.delete`／`move`／`copy`)一個項目的結果,順序同請求;`errorCode` 是主機的 `files_*` 錯誤碼。
public typealias HostFilesItemResult = HostServiceProtocol.FilesItemResult

extension HostServiceProtocol.FilesRoot: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(path)
        hasher.combine(isDefault)
    }
}

extension HostServiceProtocol.DirectoryEntry: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(isDirectory)
        hasher.combine(size)
        hasher.combine(modifiedAt)
        hasher.combine(isSymlink)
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
    /// `files_disk_full`:主機的磁碟滿了或帳號配額用完,這一項沒有做。
    case diskFull
    /// `files_in_use`:主機上有別的程式正在用,這一項沒有做。
    case inUse
    /// 其他主機錯誤碼(含之後版本新增的 `files_*`)。
    case other(code: String, message: String)

    /// 主機的錯誤碼對應到的錯誤;不是檔案管理的碼回 `nil`(呼叫端另外處理,例如 `read_only_device`)。
    /// `files_already_exists`、`files_not_utf8` 等沒有專屬 case 的碼是 `.other`(寫入類畫面各自判讀)。
    public init?(code: HostServiceProtocol.ErrorCode, message: String) {
        switch code {
        case .filesOutOfScope: self = .outOfScope
        case .filesNotFound: self = .notFound
        case .filesNotDirectory: self = .notDirectory
        case .filesNotFile: self = .notFile
        case .filesVersionMismatch: self = .versionMismatch
        case .filesTooLarge: self = .tooLarge
        case .filesPermissionDenied: self = .permissionDenied
        case .filesUnsupported: self = .unsupported
        case .filesDiskFull: self = .diskFull
        case .filesInUse: self = .inUse
        case .filesAlreadyExists, .filesNotUtf8, .filesKindMismatch, .filesProtected: self = .other(code: code.rawValue, message: message)
        default: return nil
        }
    }

    /// 以穩定字串碼(`files_*`)建立;不是已知的檔案管理碼回 `nil`。
    public init?(code: String, message: String) {
        guard let known = HostServiceProtocol.ErrorCode(rawValue: code) else { return nil }
        self.init(code: known, message: message)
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
