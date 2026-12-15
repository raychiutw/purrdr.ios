import Foundation
import Testing
import PurrdrCore
@testable import PurrdrFeatures

/// App 主色只有一個來源:`BrandColor`(核心)加 Asset Catalog 的 `AccentColor`(Asset 只能寫字面值,由這裡比對)。
/// 要換品牌色:改 `BrandColor.swift` 與 `AccentColor.colorset/Contents.json` 兩處,再改下面 `pinnedHex`(DESIGN.md「主色」段有步驟)。
@Suite("品牌色單一來源")
struct BrandColorUsageTests {
    static let pinnedHex = "#258B69"

    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// 舊主色(翡翠綠四值與輸入元件深色值):不得再出現在原始碼。
    static let retiredHexes = ["0B7A5C", "3CCF9E", "075C45", "5DE0B3", "15805F"]

    private static func textFiles(under folder: String, extensions: Set<String>) -> [(path: String, text: String)] {
        let base = root.appending(path: folder)
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { return [] }
        var result: [(String, String)] = []
        for case let url as URL in walker where extensions.contains(url.pathExtension) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            result.append((url.path.replacingOccurrences(of: root.path + "/", with: ""), text))
        }
        return result
    }

    @Test("共用常數就是定案的主色")
    func sharedConstantIsPinned() {
        #expect(BrandColor.hex == Self.pinnedHex)
        #expect(BrandColor.theme == ThemeColor(hex: Self.pinnedHex))
    }

    @Test("Asset Catalog 的 AccentColor 四個值等於 BrandColor 推導的一對(淺、深)加增加對比")
    func accentColorAssetMatchesBrandColor() throws {
        let asset = try AccentColorTests.accentColorAsset()
        #expect(asset.light == BrandColor.accentLight, "淺色 \(asset.light)")
        #expect(asset.dark == BrandColor.accentDark, "深色 \(asset.dark)")
        #expect(asset.lightHighContrast == BrandColor.accentLightHighContrast)
        #expect(asset.darkHighContrast == BrandColor.accentDarkHighContrast)
    }

    @Test("推導的一對由 BrandColor.theme 往黑、白混合而來,不是另存的色值")
    func pairIsDerivedFromBase() {
        let black = ThemeColor(red: 0, green: 0, blue: 0)
        let white = ThemeColor(red: 0xFF, green: 0xFF, blue: 0xFF)
        #expect(BrandColor.accentLight == BrandColor.theme.mixed(with: black, amount: 0.12))
        #expect(BrandColor.accentDark == BrandColor.theme.mixed(with: white, amount: 0.20))
    }

    @Test("原始碼沒有舊主色的色值;主色 hex 只出現在共用常數(例外在該行寫 // brandColor:exempt 原因)")
    func noHandWrittenBrandHex() {
        var violations: [String] = []
        let files = Self.textFiles(under: "src", extensions: ["swift", "json", "html", "js"]) + Self.textFiles(under: "tests", extensions: ["swift"])
        for file in files {
            if file.path == "src/PurrdrCore/BrandColor.swift" || file.path.hasSuffix("BrandColorUsageTests.swift") { continue }
            if file.path.hasSuffix("AccentColor.colorset/Contents.json") { continue }
            for (index, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if line.contains("brandColor:exempt") { continue }
                let upper = line.uppercased()
                let stale = file.path.hasPrefix("tests/") ? Self.retiredHexes : Self.retiredHexes + ["258B69"]
                if stale.contains(where: { upper.contains($0) }) { violations.append("\(file.path):\(index + 1)") }
            }
        }
        #expect(files.count > 100, "掃描器找不到原始碼")
        #expect(violations.isEmpty, "主色一律取自 BrandColor:\n\(violations.joined(separator: "\n"))")
    }
}
