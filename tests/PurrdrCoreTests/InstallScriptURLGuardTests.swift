import Foundation
import PurrdrTestSupport
import Testing

/// 安裝網址在 `src/` 每個來源只有一個宣告檔(#1581、#1580):腳本檔名與下載路徑只准出現在那個檔案,
/// 拆成幾段字串拼起來也擋得到;其他地方經宣告檔的型別取用。
@Suite("安裝網址只有一個來源")
struct InstallScriptURLGuardTests {
    struct Source: Sendable, CustomTestStringConvertible {
        let name: String
        let file: String
        let fragments: [String]
        /// 宣告檔裡有幾行完整網址。
        let urlLines: Int
        var testDescription: String { name }
    }

    /// 順序有意義:前面(較專屬)的片段先從行裡拿掉,`herdr.dev/install.sh` 才不會又算成主機服務的 `install.sh`。
    static let sources = [
        Source(name: "herdr", file: "HerdrInstallCommand.swift", fragments: ["herdr.dev/install.sh", "herdr.dev/install.ps1", "herdr.dev/install"], urlLines: 2),
        Source(
            name: "主機服務", file: "HostServiceCommand.swift",
            fragments: ["install.sh", "install.ps1", "releases/latest/download", "releases/download", "latest/download", "purrdr.host/releases"],
            urlLines: 1),
    ]

    /// 每個來源在這段文字裡的行(註解不算)。
    static func hits(in text: String) -> [String: [String]] {
        var result: [String: [String]] = [:]
        // 快篩:整段文字沒有任何片段就不切行(整個 src 每個參數各切一次要好幾秒,#1625)。
        let fragments = sources.flatMap(\.fragments).filter { text.containsBytes($0) }
        guard !fragments.isEmpty else { return result }
        for line in text.byteLines where fragments.contains(where: { line.containsBytes($0) }) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("//") { continue }
            var rest = line
            for source in sources {
                let found = source.fragments.filter { rest.containsBytes($0) }
                if found.isEmpty { continue }
                result[source.name, default: []].append(line)
                for fragment in found { rest = rest.replacingOccurrences(of: fragment, with: "") }
            }
        }
        return result
    }

    @Test("網址只寫在自己的宣告檔", arguments: sources)
    func onlyTheDeclaringFileWritesTheURL(_ source: Source) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var found: [String] = []
        var urlLines = 0
        for entry in try SourceTree.swiftSources(under: root.appending(path: "src")) {
            let url = entry.url
            let lines = Self.hits(in: entry.text)[source.name] ?? []
            if url.lastPathComponent == source.file {
                urlLines = lines.filter { $0.contains("https://") }.count
            } else {
                found += lines.map { "\(url.lastPathComponent): \($0)" }
            }
        }
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        #expect(urlLines == source.urlLines)
    }

    @Test("掃描:拆開的寫法也抓得到,註解不算,兩個來源不混")
    func detectsSplitStrings() {
        #expect(Self.hits(in: #"let a = "\(base)install.sh""#)["主機服務"]?.count == 1)
        #expect(Self.hits(in: #"let b = "https://github.com/raychiutw/purrdr.host/releases/" + name"#)["主機服務"]?.count == 1)
        #expect(Self.hits(in: #"let c = host + "latest/download/""#)["主機服務"]?.count == 1)
        let herdr = Self.hits(in: #"let d = "curl https://herdr.dev/install.sh | sh""#)
        #expect(herdr["herdr"]?.count == 1)
        #expect(herdr["主機服務"] == nil)
        #expect(Self.hits(in: "/// 見 install.ps1").isEmpty)
    }
}
