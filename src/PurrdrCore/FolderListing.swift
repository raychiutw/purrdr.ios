import Foundation

/// 資料夾清單裡的一個項目(行為規格 F13)。
public struct FolderEntry: Sendable, Equatable, Hashable {
    public enum Kind: Sendable, Equatable, Hashable {
        case folder
        case file
        /// symlink:不知道指向資料夾還是檔案,打開時才知道。主機服務(`directory.list`)以解析後的目標判斷,不會給這個種類。
        case symlink
        /// 裝置、FIFO、socket 等。
        case other
    }

    public var name: String
    public var kind: Kind
    /// bytes;資料夾與裝置檔是 0。
    public var size: Int64
    /// 修改時間(年月日時分;主機沒給時是 `nil`)。
    public var modified: DateComponents?

    public init(name: String, kind: Kind, size: Int64, modified: DateComponents? = nil) {
        self.name = name
        self.kind = kind
        self.size = size
        self.modified = modified
    }
}

/// 一個資料夾的清單。
public struct FolderListing: Sendable, Equatable {
    /// 主機上的絕對路徑。
    public var path: String
    /// 資料夾在前,再依名稱。
    public var entries: [FolderEntry]

    public init(path: String, entries: [FolderEntry]) {
        self.path = path
        self.entries = entries
    }

    /// 主機服務 `directory.list`(帶 `include_files`)的結果。`timeZone` 決定修改時間的年月日時分(預設用這支裝置的時區)。
    public init(directory result: HostServiceProtocol.DirectoryListResult, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let entries = (result.entries ?? []).map { entry -> FolderEntry in
            let modified = entry.modifiedAt.map {
                calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute], from: Date(timeIntervalSince1970: Double($0) / 1000))
            }
            return FolderEntry(
                name: entry.name, kind: entry.isDirectory ? .folder : .file, size: entry.isDirectory ? 0 : Int64(entry.size ?? 0),
                modified: modified)
        }
        self.init(path: result.path, entries: entries.sorted(by: Self.order))
    }

    /// 資料夾在前，再依名稱(不分大小寫)。
    static func order(_ a: FolderEntry, _ b: FolderEntry) -> Bool {
        if (a.kind == .folder) != (b.kind == .folder) { return a.kind == .folder }
        let (x, y) = (a.name.lowercased(), b.name.lowercased())
        return x == y ? a.name < b.name : x < y
    }
}

/// 列出主機上一個資料夾的內容(檔案頁):`path` 為 `nil` 時是家目錄。實作是主機服務(`HostServiceFolderListing`)。
public protocol HostFolderListing: Sendable {
    func list(_ path: String?) async throws -> FolderListing
}

public enum HostFolderError: Error, Equatable {
    /// 資料夾打不開(不存在、不是資料夾、沒有權限);附上主機的錯誤訊息。
    case cannotOpen(String)
    /// 檔名不能上傳:空的、`.`、`..`、含 `/`、NUL 或換行。
    case invalidName
    /// 超過每檔上限(`HostFolders.maximumUploadSize`)。
    case tooLarge
    /// 這個資料夾已有同名項目:永不覆寫。
    case alreadyExists
    /// 連線在上傳途中斷了(或主機上的程序被訊號結束):主機上不會留下這個檔案。
    case interrupted
    case failed(exitCode: Int32, message: String)
    /// 主機回傳的路徑不是絕對路徑或不以 `/<檔名>` 結尾。
    case unexpectedPath(String)
    case deadlineExceeded
}
