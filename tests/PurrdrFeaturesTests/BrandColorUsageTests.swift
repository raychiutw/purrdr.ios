import Foundation
import Testing
import PurrdrCore
@testable import PurrdrDesign
@testable import PurrdrFeatures

/// 不能引用程式的檔案(Asset Catalog 的 `AccentColor`、app 圖示的 SVG 與 `icon.json`)只能寫字面值,這裡跟色票表格比對,
/// 改了表格沒改它們會紅(#1595):`AccentColor` 對 `accent-tint`,圖示的綠對 `brand-solid`。
@Suite("品牌色單一來源")
struct BrandColorUsageTests {
    @Test("Asset Catalog 的 AccentColor 四個值等於表格的 accent-tint")
    func accentColorAssetMatchesTable() throws {
        let asset = try AccentColorTests.accentColorAsset()
        let table = Token.accentTint.shade
        #expect(asset.light == ThemeColor(table.light), "淺色 \(asset.light)")
        #expect(asset.dark == ThemeColor(table.dark), "深色 \(asset.dark)")
        #expect(asset.lightHighContrast == ThemeColor(table.lightHighContrast), "淺色增加對比 \(asset.lightHighContrast)")
        #expect(asset.darkHighContrast == ThemeColor(table.darkHighContrast), "深色增加對比 \(asset.darkHighContrast)")
    }

    @Test("app 圖示貓掌(SVG 填色,含 Beta)與 icon.json 的深色外觀指定都等於表格的 brand-solid")
    func accentColorEqualsAppIconGreen() throws {
        let table = Token.brandSolid.shade
        #expect(table.light == table.dark, "圖示的固定綠不隨外觀變")
        let green = ThemeColor(table.light)
        let root = ColorHexGuardTests.root.appending(path: "src/App/Purrdr")
        for folder in ["AppIcon.icon", "AppIconBeta.icon"] {
            let svg = try String(contentsOf: root.appending(path: "\(folder)/Assets/1-paw.svg"), encoding: .utf8)
            let fill = try #require(svg.firstMatch(of: /<g fill="(#[0-9A-Fa-f]{6})"/)).1
            #expect(ThemeColor(hex: String(fill)) == green, "\(folder) SVG 填色 \(fill)")
        }
        let data = try Data(contentsOf: root.appending(path: "AppIcon.icon/icon.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let layers = (json["groups"] as? [[String: Any]] ?? []).flatMap { $0["layers"] as? [[String: Any]] ?? [] }
        let paw = try #require(layers.first { $0["image-name"] as? String == "1-paw.svg" })
        let dark = try #require((paw["fill-specializations"] as? [[String: Any]] ?? []).first { $0["appearance"] as? String == "dark" })
        let solid = try #require((dark["value"] as? [String: Any])?["solid"] as? String)
        let parts = solid.replacingOccurrences(of: "srgb:", with: "").split(separator: ",").compactMap { Double($0) }
        #expect(parts.count == 4)
        for (actual, want) in zip(parts, [green.red, green.green, green.blue].map { Double($0) / 255 }) {
            #expect(abs(actual - want) < 0.001, "icon.json 深色外觀 \(solid)")
        }
    }
}
