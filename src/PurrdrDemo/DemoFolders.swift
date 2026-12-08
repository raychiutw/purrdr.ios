import Foundation
import PurrdrCore

/// Demo 主機的資料夾(檔案瀏覽，行為規格 F13):家目錄 `/Users/demo` 與三個 workspace 的資料夾。
/// 新增對話的資料夾瀏覽也經 `directory.list`,同一棵樹。
///
/// 清單經主機服務的 `directory.list`(`DemoHostServiceTransport`);上傳經 `folder.upload.*`。
/// 上傳的檔案只記名稱與大小(內容不保存),重開 app 就消失。
struct DemoFolders {
    struct Item {
        var name: String
        var isFolder: Bool
        var size: Int
    }

    static let home = "/Users/demo"

    /// 一開始的內容(上傳前)。
    static let initialTree: [String: [Item]] = [
        "/Users/demo": [
            Item(name: "ledger", isFolder: true, size: 160),
            Item(name: "notes", isFolder: true, size: 128),
            Item(name: "weather-app", isFolder: true, size: 192),
            Item(name: ".zshrc", isFolder: false, size: 214),
            Item(name: "README.md", isFolder: false, size: 1_380),
        ],
        "/Users/demo/ledger": [
            Item(name: "reports", isFolder: true, size: 64),
            Item(name: "export.csv", isFolder: false, size: 48_211),
            Item(name: "ledger.py", isFolder: false, size: 6_532),
        ],
        "/Users/demo/ledger/reports": [],
        // 聊天檔案卡片「在檔案中顯示」的落點(`-demoAgentFiles` 的 CSVExport.swift 在這裡);不列在 ledger 的清單裡,瀏覽家目錄的畫面不變。
        "/Users/demo/ledger/Sources": [
            Item(name: "Ledger", isFolder: true, size: 96),
        ],
        "/Users/demo/ledger/Sources/Ledger": [
            Item(name: "CSVExport.swift", isFolder: false, size: 1_204),
        ],
        "/Users/demo/notes": [
            Item(name: "inbox.md", isFolder: false, size: 912),
        ],
        "/Users/demo/weather-app": [
            Item(name: "forecast.swift", isFolder: false, size: 3_074),
            Item(name: "Package.swift", isFolder: false, size: 611),
        ],
        "/Users": [
            Item(name: "demo", isFolder: true, size: 256),
        ],
        "/": [
            Item(name: "Users", isFolder: true, size: 160),
        ],
    ]

    private var folders = Self.initialTree

    /// 資料夾的內容;不存在是 `nil`。主機服務的 `directory.list` 用。
    func items(at path: String) -> [Item]? { folders[path] }

    /// 範例項目的修改時間(2026-11-16 09:41 UTC,epoch 毫秒)。
    static let modifiedAt = 1_794_822_060_000

    /// 上傳:資料夾不存在是 `nil`;同名項目已存在時自動改名成 `name (1).ext`(永不覆寫);只記名稱與大小(內容不保存)。
    mutating func recordUpload(folder: String, name: String, size: Int) -> FolderUploadOutcome? {
        guard let existing = folders[folder] else { return nil }
        let taken = Set(existing.map(\.name))
        var finalName = name
        var counter = 1
        while taken.contains(finalName) {
            let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 }
            finalName = dot.map { "\(name[..<$0]) (\(counter))\(name[$0...])" } ?? "\(name) (\(counter))"
            counter += 1
        }
        folders[folder, default: []].append(Item(name: finalName, isFolder: false, size: size))
        return FolderUploadOutcome(path: "\(folder == "/" ? "" : folder)/\(finalName)", renamed: finalName != name)
    }
}
