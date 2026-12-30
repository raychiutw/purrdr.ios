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
    /// 示範「檔案正在使用」(`files_in_use`):這個檔案不能刪除、改名、移動、覆寫。
    static let inUsePath = "/Users/demo/weather-app/in-use.log"
    /// 示範「磁碟滿了」(`files_disk_full`):這個資料夾裡寫不進任何東西(刪除可以,本來就是清空間)。
    static let diskFullPath = "/Users/demo/weather-app/full-disk"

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
            Item(name: "in-use.log", isFolder: false, size: 2_048),
            Item(name: "full-disk", isFolder: true, size: 96),
        ],
        "/Users/demo/weather-app/full-disk": [
            Item(name: "draft.md", isFolder: false, size: 128),
        ],
        "/Users": [
            Item(name: "demo", isFolder: true, size: 256),
        ],
        "/": [
            Item(name: "Users", isFolder: true, size: 160),
        ],
    ]

    private var folders = Self.initialTree
    /// 文字編輯寫入過(或新增)的檔案內容與寫入次數(路徑 → 內容);其餘檔案的內容是 `demoBody(named:)` 的固定說明文字。
    private var texts: [String: (text: String, edits: Int)] = [:]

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

    // MARK: - 主機檔案管理(`files.*`):刪除、重新命名、新增資料夾、移動、複製、文字編輯

    typealias Failure = HostServiceProtocol.ErrorCode

    /// Demo 的檔案沒有真的內容:沒編輯過的檔案是一段固定的說明文字(下載與文字編輯都以它為準)。
    static func demoBody(named name: String) -> String {
        "Demo file: \(name)\nThis is sample content shown by the Demo host.\n"
    }

    /// 這個路徑目前的內容(檔案要存在);編輯過的用編輯後的。
    func body(at path: String) -> Data? {
        guard let item = item(at: path), !item.isFolder else { return nil }
        return Data((texts[path]?.text ?? Self.demoBody(named: item.name)).utf8)
    }

    /// 下載的版本(大小-修改時間奈秒,不透明字串):編輯過的檔案修改時間會變。
    func downloadVersion(at path: String) -> String? {
        guard let body = body(at: path) else { return nil }
        return "\(body.count)-\(Self.modifiedAt * 1_000_000 + (texts[path]?.edits ?? 0))"
    }

    /// 文字檔的版本(內容雜湊,不透明字串,不能與下載版本互比)。
    static func textVersion(of text: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        return "demo-" + String(hash, radix: 16)
    }

    /// 不是文字的副檔名:文字編輯回 `files_not_utf8`(只能下載)。
    static func isBinary(name: String) -> Bool {
        let binary: Set<String> = ["png", "jpg", "jpeg", "gif", "pdf", "zip", "gz", "mov", "mp4", "iso", "bin"]
        return binary.contains((name.split(separator: ".").last.map(String.init) ?? "").lowercased())
    }

    func item(at path: String) -> Item? {
        guard let parent = HostPathSyntax.parent(of: path), let name = HostPathSyntax.lastComponent(path).map(String.init) else { return nil }
        return folders[parent]?.first { $0.name == name }
    }

    private static func join(_ folder: String, _ name: String) -> String { (folder == "/" ? "" : folder) + "/" + name }

    private func isUnder(_ key: String, _ path: String) -> Bool { key == path || key.hasPrefix(path + "/") }

    /// 動到這個路徑會不會碰到正在使用的檔案(刪掉或搬走整個上層資料夾也算)。
    private func touchesInUse(_ path: String) -> Bool { item(at: Self.inUsePath) != nil && isUnder(Self.inUsePath, path) }

    /// 要在這個資料夾裡寫東西,主機的磁碟卻滿了。
    func isDiskFull(folder: String?) -> Bool { folder.map { isUnder($0, Self.diskFullPath) } == true }

    /// 刪除前的預覽:這一項底下有幾個檔案、幾個資料夾(不含自己);不存在是 `nil`。
    func counts(at path: String) -> (files: Int, directories: Int)? {
        guard let item = item(at: path) else { return nil }
        if !item.isFolder { return (0, 0) }
        let keys = folders.keys.filter { isUnder($0, path) }
        let files = keys.reduce(0) { total, key in total + (folders[key] ?? []).filter { !$0.isFolder }.count }
        return (files, keys.filter { $0 != path }.count)
    }

    mutating func delete(_ path: String) -> Failure? {
        guard let parent = HostPathSyntax.parent(of: path), item(at: path) != nil else { return .filesNotFound }
        if touchesInUse(path) { return .filesInUse }
        folders[parent]?.removeAll { $0.name == HostPathSyntax.lastComponent(path).map(String.init) }
        for key in Array(folders.keys) where isUnder(key, path) { folders[key] = nil }
        for key in Array(texts.keys) where isUnder(key, path) { texts[key] = nil }
        return nil
    }

    mutating func rename(_ path: String, to newName: String) -> (newPath: String, failure: Failure?) {
        guard let parent = HostPathSyntax.parent(of: path), let old = item(at: path) else { return (path, .filesNotFound) }
        if touchesInUse(path) { return (path, .filesInUse) }
        if isDiskFull(folder: parent) { return (path, .filesDiskFull) }
        if folders[parent]?.contains(where: { $0.name == newName }) == true { return (path, .filesAlreadyExists) }
        let target = Self.join(parent, newName)
        guard let index = folders[parent]?.firstIndex(where: { $0.name == old.name }) else { return (path, .filesNotFound) }
        folders[parent]?[index].name = newName
        relocate(from: path, to: target, copying: false)
        return (target, nil)
    }

    mutating func makeDirectory(_ path: String) -> Failure? {
        guard let parent = HostPathSyntax.parent(of: path), let name = HostPathSyntax.lastComponent(path).map(String.init), folders[parent] != nil
        else { return .filesNotFound }
        if isDiskFull(folder: parent) { return .filesDiskFull }
        if folders[parent]?.contains(where: { $0.name == name }) == true { return .filesAlreadyExists }
        folders[parent]?.append(Item(name: name, isFolder: true, size: 64))
        folders[path] = []
        return nil
    }

    /// 移動或複製一項到 `destination` 資料夾;成功回實際路徑。
    mutating func transfer(_ path: String, into destination: String, copying: Bool) -> (path: String, failure: Failure?) {
        guard let source = item(at: path), let parent = HostPathSyntax.parent(of: path) else { return (path, .filesNotFound) }
        guard folders[destination] != nil else { return (path, .filesNotFound) }
        if source.isFolder, isUnder(destination, path) { return (path, .filesOutOfScope) }
        if !copying, touchesInUse(path) { return (path, .filesInUse) }
        if isDiskFull(folder: destination) { return (path, .filesDiskFull) }
        if folders[destination]?.contains(where: { $0.name == source.name }) == true { return (path, .filesAlreadyExists) }
        let target = Self.join(destination, source.name)
        folders[destination]?.append(source)
        if !copying { folders[parent]?.removeAll { $0.name == source.name } }
        relocate(from: path, to: target, copying: copying)
        return (target, nil)
    }

    /// 把 `from` 底下的資料夾與文字內容換到 `to`(`copying` 時保留原本的)。
    private mutating func relocate(from: String, to: String, copying: Bool) {
        for key in Array(folders.keys) where isUnder(key, from) {
            let moved = to + key.dropFirst(from.count)
            folders[moved] = folders[key]
            if !copying { folders[key] = nil }
        }
        for key in Array(texts.keys) where isUnder(key, from) {
            let moved = to + key.dropFirst(from.count)
            texts[moved] = texts[key]
            if !copying { texts[key] = nil }
        }
    }

    /// 寫文字檔:`expectedVersion` 為 `nil` 是新增(已存在回 `files_already_exists`)。
    enum TextWrite {
        case written(version: String, size: Int)
        case versionMismatch(version: String, size: Int)
        case failed(Failure)
    }

    mutating func writeText(_ text: String, to path: String, expectedVersion: String?) -> TextWrite {
        guard let parent = HostPathSyntax.parent(of: path), let name = HostPathSyntax.lastComponent(path).map(String.init), folders[parent] != nil
        else { return .failed(.filesNotFound) }
        let existing = item(at: path)
        if existing?.isFolder == true { return .failed(.filesNotFile) }
        if path == Self.inUsePath, existing != nil { return .failed(.filesInUse) }
        if isDiskFull(folder: parent) { return .failed(.filesDiskFull) }
        if let expectedVersion {
            guard existing != nil, let current = body(at: path).map({ String(decoding: $0, as: UTF8.self) }) else { return .failed(.filesNotFound) }
            if Self.textVersion(of: current) != expectedVersion { return .versionMismatch(version: Self.textVersion(of: current), size: current.utf8.count) }
        } else if existing != nil {
            return .failed(.filesAlreadyExists)
        }
        let size = text.utf8.count
        if let index = folders[parent]?.firstIndex(where: { $0.name == name }) {
            folders[parent]?[index].size = size
        } else {
            folders[parent]?.append(Item(name: name, isFolder: false, size: size))
        }
        texts[path] = (text, (texts[path]?.edits ?? 0) + 1)
        return .written(version: Self.textVersion(of: text), size: size)
    }
}
