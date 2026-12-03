import Foundation
import PurrdrCore

/// 檔案頁的資料夾清單經主機服務(`directory.list` 帶 `include_files`,#783;SSH 橋接與 HTTPS 共用)。
/// 沒指定路徑時列家目錄(`welcome.home_directory`);主機服務太舊的錯誤原樣丟出,畫面說明要更新。
public struct HostServiceFolderListing: HostFolderListing {
    private let browser: any DirectoryBrowsing
    private let timeZone: TimeZone

    public init(browser: any DirectoryBrowsing, timeZone: TimeZone = .current) {
        self.browser = browser
        self.timeZone = timeZone
    }

    public func list(_ path: String?) async throws -> FolderListing {
        let target: String
        if let path {
            target = path
        } else {
            guard let home = try await browser.homeDirectory(), !home.isEmpty else { throw HostFolderError.cannotOpen("") }
            target = home
        }
        do {
            let result = try await browser.listDirectory(path: target, includeFiles: true)
            return FolderListing(directory: result, timeZone: timeZone)
        } catch is DirectoryListError {
            throw HostFolderError.cannotOpen("")
        }
    }
}
