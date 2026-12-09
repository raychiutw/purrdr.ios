import Foundation
import Testing

/// 檔案 tab 在這台主機不支援時的文字(#1132):使用者不懂 SSH,畫面不提 SSH、不解釋原理。
@Suite("檔案 tab 不支援的文字")
struct FilesUnsupportedCopyTests {
    static let title: String = "Update the Host Service to Manage Files"
    static let message: String = "Update the Purrdr host service to manage files. Run this on the host:"

    @Test("原始碼的檔案 tab 不支援畫面不再提 SSH 連線")
    func sourceDoesNotMentionSSH() throws {
        let url: URL = SourceScan.Target.features.folder.appending(path: "TopLevelTabs.swift")
        let text: String = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("Files need an SSH connection"))
        #expect(text.contains("\"\(Self.title)\""))
        // 說明與指令集中在 `HostServiceUpdateHint`(#1150),畫面從那裡取字。
        let hint: String = try String(
            contentsOf: SourceScan.Target.features.folder.deletingLastPathComponent().appending(path: "PurrdrAgentFeatures/HostServiceUpdateHint.swift"),
            encoding: .utf8)
        #expect(hint.contains("\"\(Self.message)\""))
    }

    @Test("新文字在 catalog 有繁體中文,舊文字已移除")
    func catalogHasNewCopy() throws {
        let entries = try StringCatalogTests.entries()
        let keys: [String] = entries.map { $0.key }
        #expect(!keys.contains("Files need an SSH connection. This host connects through the host service."))
        #expect(!keys.contains("Files Aren’t Available"))
        #expect(!keys.contains("This Host Can’t Manage Files Here Yet"))
        #expect(!keys.contains("This will be available in a later version."))
        let title = entries.first { $0.key == Self.title }
        let message = entries.first { $0.key == Self.message }
        #expect(title?.chinese == ["更新主機服務才能管理檔案"])
        #expect(message?.chinese == ["更新 Purrdr 主機服務後才能管理檔案。請在主機上執行："])
    }
}
