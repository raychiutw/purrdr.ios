import Foundation
import Testing

/// 主機服務安裝網址在 `src/` 只寫一處(#1581):其他地方經 `HostServiceCommand` 取用。
@Suite("安裝網址只有一個來源")
struct InstallScriptURLGuardTests {
    @Test func onlyOneLineInSourcesWritesTheDownloadURL() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files = try #require(FileManager.default.enumerator(at: root.appending(path: "src"), includingPropertiesForKeys: nil))
        var found: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            guard text.contains("releases/latest/download") else { continue }
            for line in text.split(separator: "\n") where line.contains("releases/latest/download") {
                found.append("\(url.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(found.count == 1, "\(found.joined(separator: "\n"))")
    }
}
