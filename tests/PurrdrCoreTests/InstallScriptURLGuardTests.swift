import Foundation
import Testing

/// 主機服務安裝網址在 `src/` 只寫一處(#1581):腳本檔名與 releases 下載路徑只准出現在 `HostServiceCommand.swift`,
/// 拆成幾段字串拼起來也擋得到;其他地方經 `HostServiceCommand` 取用。
@Suite("安裝網址只有一個來源")
struct InstallScriptURLGuardTests {
    static let fragments = ["install.sh", "install.ps1", "releases/latest/download", "releases/download", "latest/download", "purrdr.host/releases"]
    static let source = "HostServiceCommand.swift"

    static func hits(in text: String) -> [String] {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in !line.hasPrefix("//") && fragments.contains { line.contains($0) } }
    }

    @Test func onlyHostServiceCommandWritesTheDownloadURL() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = try #require(FileManager.default.enumerator(at: root.appending(path: "src"), includingPropertiesForKeys: nil))
        var found: [String] = []
        var urlLines = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let lines = Self.hits(in: try String(contentsOf: url, encoding: .utf8))
            if url.lastPathComponent == Self.source {
                urlLines = lines.filter { $0.contains("https://") }.count
            } else {
                found += lines.map { "\(url.lastPathComponent): \($0)" }
            }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        #expect(urlLines == 1, "下載網址只寫一行")
    }

    @Test("掃描:拆開的寫法也抓得到,註解不算")
    func detectsSplitStrings() {
        #expect(Self.hits(in: #"let a = "\(base)install.sh""#).count == 1)
        #expect(Self.hits(in: #"let b = "https://github.com/raychiutw/purrdr.host/releases/" + name"#).count == 1)
        #expect(Self.hits(in: #"let c = host + "latest/download/""#).count == 1)
        #expect(Self.hits(in: "/// 見 install.ps1").isEmpty)
    }
}
