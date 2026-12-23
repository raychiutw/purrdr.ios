import Foundation
import Testing
import PurrdrCore
@testable import PurrdrDesign
@testable import PurrdrFeatures

/// App 主色只有一個來源:`BrandColor`(`PurrdrDesign`)加 Asset Catalog 的 `AccentColor`(Asset 只能寫字面值,由這裡比對)。
/// 全 app 只有一個綠(#1416):淺色與深色都是 app icon 的 `#6DB19A`,增加對比的兩個值另計。
/// 要換品牌色:改 `BrandColor.swift`、`AccentColor.colorset/Contents.json` 與 app icon(含 Beta)兩處,再改下面 `pinnedLight`／`pinnedDark`(DESIGN.md「主色」段有步驟)。
@Suite("品牌色單一來源")
struct BrandColorUsageTests {
    static let pinnedLight = "#6DB19A"
    static let pinnedDark = "#6DB19A"

    @Test("共用常數是定案的淺、深一對")
    func sharedConstantIsPinned() {
        #expect(BrandHex.light == Self.pinnedLight && ThemeColor(BrandColor.light) == ThemeColor(hex: Self.pinnedLight))
        #expect(BrandHex.dark == Self.pinnedDark && ThemeColor(BrandColor.dark) == ThemeColor(hex: Self.pinnedDark))
    }

    @Test("Asset Catalog 的 AccentColor 四個值等於 BrandColor(淺、深加各自的增加對比)")
    func accentColorAssetMatchesBrandColor() throws {
        let asset = try AccentColorTests.accentColorAsset()
        #expect(asset.light == ThemeColor(BrandColor.light), "淺色 \(asset.light)")
        #expect(asset.dark == ThemeColor(BrandColor.dark), "深色 \(asset.dark)")
        #expect(asset.lightHighContrast == ThemeColor(BrandColor.lightHighContrast))
        #expect(asset.darkHighContrast == ThemeColor(BrandColor.darkHighContrast))
    }

    @Test("淺色與深色的主色是同一個綠,等於 app icon 貓掌(SVG 填色,含 Beta)與 icon.json 的深色外觀指定")
    func accentColorEqualsAppIconGreen() throws {
        let asset = try AccentColorTests.accentColorAsset()
        #expect(BrandColor.light == BrandColor.dark)
        #expect(asset.light == asset.dark)
        let root = ColorHexGuardTests.root.appending(path: "src/App/Purrdr")
        for folder in ["AppIcon.icon", "AppIconBeta.icon"] {
            let svg = try String(contentsOf: root.appending(path: "\(folder)/Assets/1-paw.svg"), encoding: .utf8)
            let fill = try #require(svg.firstMatch(of: /<g fill="(#[0-9A-Fa-f]{6})"/)).1
            #expect(ThemeColor(hex: String(fill)) == asset.light, "\(folder) SVG 填色 \(fill)")
            #expect(ThemeColor(hex: String(fill)) == asset.dark)
        }
        let data = try Data(contentsOf: root.appending(path: "AppIcon.icon/icon.json"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let layers = (json["groups"] as? [[String: Any]] ?? []).flatMap { $0["layers"] as? [[String: Any]] ?? [] }
        let paw = try #require(layers.first { $0["image-name"] as? String == "1-paw.svg" })
        let dark = try #require((paw["fill-specializations"] as? [[String: Any]] ?? []).first { $0["appearance"] as? String == "dark" })
        let solid = try #require((dark["value"] as? [String: Any])?["solid"] as? String)
        let parts = solid.replacingOccurrences(of: "srgb:", with: "").split(separator: ",").compactMap { Double($0) }
        #expect(parts.count == 4)
        for (actual, want) in zip(parts, [asset.light.red, asset.light.green, asset.light.blue].map { Double($0) / 255 }) {
            #expect(abs(actual - want) < 0.001, "icon.json 深色外觀 \(solid)")
        }
    }
}
