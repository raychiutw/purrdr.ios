import Foundation

/// 檔案頁的資料夾清單經主機檔案管理(`files.list`,#1137):取代 `directory.list`(`HostServiceFolderListing`)。
/// 沒指定路徑時列預設根目錄(沒有預設就列第一個允許的根目錄;一個都沒有時 `outOfScope`);
/// 分頁以游標接續(`FolderListing.nextCursor`),主機給的順序原樣保留(排序在畫面 model)。
/// 路徑在允許範圍外丟 `HostFileManagementError.outOfScope`,畫面據此顯示允許的根目錄。
public struct HostFilesFolderListing: HostFolderListing {
    private let files: any HostFileManaging
    private let timeZone: TimeZone
    private let pageSize: Int?

    /// - Parameter pageSize: 單頁筆數;`nil` 用主機的上限。
    public init(files: any HostFileManaging, timeZone: TimeZone = .current, pageSize: Int? = nil) {
        self.files = files
        self.timeZone = timeZone
        self.pageSize = pageSize
    }

    public func list(_ path: String?) async throws -> FolderListing {
        try await list(path, cursor: nil)
    }

    public func list(_ path: String?, cursor: String?) async throws -> FolderListing {
        let target: String
        if let path {
            target = path
        } else {
            let roots = try await files.filesRoots().roots
            guard let start = roots.first(where: \.isDefault) ?? roots.first else { throw HostFileManagementError.outOfScope }
            target = start.path
        }
        let page = try await files.filesList(path: target, cursor: cursor, limit: pageSize)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let entries = page.entries.map { entry -> FolderEntry in
            let modified = entry.modifiedAt.map {
                calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute], from: Date(timeIntervalSince1970: Double($0) / 1000))
            }
            return FolderEntry(
                name: entry.name, kind: entry.isDirectory ? .folder : .file,
                size: entry.isDirectory ? 0 : Int64(entry.size ?? 0), modified: modified)
        }
        return FolderListing(path: page.path, entries: entries, nextCursor: page.nextCursor)
    }
}
