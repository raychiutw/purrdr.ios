import Foundation
import Testing

/// Beta App 圖示(AppIconBeta.icon,#1322、ADR-0035):與正式圖示只差左上角的橘色 BETA 緞帶。
@Suite("Beta App 圖示")
struct AppIconBetaTests {
    static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let official = root.appending(path: "src/App/Purrdr/AppIcon.icon")
    static let beta = root.appending(path: "src/App/Purrdr/AppIconBeta.icon")

    static func json(_ folder: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: folder.appending(path: "icon.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func groups(_ folder: URL) throws -> [[String: Any]] {
        try #require(try json(folder)["groups"] as? [[String: Any]])
    }

    static func layers(_ group: [String: Any]) -> [[String: Any]] { group["layers"] as? [[String: Any]] ?? [] }

    static func asset(_ folder: URL, _ name: String) throws -> String {
        try String(contentsOf: folder.appending(path: "Assets/\(name)"), encoding: .utf8)
    }

    /// 同一個值的穩定序列化,拿來逐位元比對 JSON 片段。
    static func canonical(_ value: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }

    @Test("Beta 圖示資料夾存在,資產是肉球、緞帶、文字三個 SVG")
    func folderExists() throws {
        let assets = try FileManager.default.contentsOfDirectory(atPath: Self.beta.appending(path: "Assets").path)
        #expect(assets.sorted() == ["1-paw.svg", "2-beta-ribbon.svg", "3-beta-text.svg"], "資產 = \(assets)")
    }

    @Test("底圖設定與肉球圖層和正式圖示逐位元相同,緞帶以外沒有差異")
    func identicalToOfficialExceptRibbon() throws {
        let official = try Self.json(Self.official), beta = try Self.json(Self.beta)
        for key in ["fill", "fill-specializations", "supported-platforms"] {
            let expected = try Self.canonical(try #require(official[key]))
            let actual = try Self.canonical(try #require(beta[key]))
            #expect(expected == actual, "\(key) 與正式圖示不同")
        }
        #expect(try Self.asset(Self.official, "1-paw.svg") == Self.asset(Self.beta, "1-paw.svg"))
        let pawGroup = try #require(Self.groups(Self.official).first)
        let betaPawGroups = try Self.groups(Self.beta).filter { Self.layers($0).contains { $0["image-name"] as? String == "1-paw.svg" } }
        #expect(betaPawGroups.count == 1)
        #expect(try Self.canonical(pawGroup) == Self.canonical(try #require(betaPawGroups.first)))
    }

    @Test("緞帶是獨立的一個群組,兩個圖層都不開 glass")
    func ribbonGroup() throws {
        let ribbonGroups = try Self.groups(Self.beta).filter { group in
            Self.layers(group).contains { ($0["image-name"] as? String)?.hasPrefix("2-") == true }
        }
        #expect(ribbonGroups.count == 1)
        let layers = Self.layers(try #require(ribbonGroups.first))
        #expect(layers.compactMap { $0["image-name"] as? String }.sorted() == ["2-beta-ribbon.svg", "3-beta-text.svg"])
        #expect(layers.allSatisfy { $0["glass"] as? Bool == false })
        // 緞帶在肉球上層(群組陣列的第一個在最上面)。
        let first = try #require(Self.groups(Self.beta).first)
        #expect(Self.layers(first).contains { $0["image-name"] as? String == "2-beta-ribbon.svg" })
    }

    @Test("緞帶與文字用路徑畫,不用 <text>")
    func noTextElement() throws {
        for name in ["2-beta-ribbon.svg", "3-beta-text.svg"] {
            let svg = try Self.asset(Self.beta, name)
            #expect(!svg.contains("<text"), "\(name) 不可有 <text>")
            #expect(svg.contains("<path"))
        }
    }

    @Test("緞帶在左上象限,並與肉球外框保有間隔")
    func ribbonIsTopLeftAndClearsPaw() throws {
        let ribbon = try Self.asset(Self.beta, "2-beta-ribbon.svg")
        let data = try #require(ribbon.firstMatch(of: /d="([^"]*)"/)).1
        let numbers = data.matches(of: /-?[0-9.]+/).compactMap { Double($0.output) }
        let points = stride(from: 0, to: numbers.count - 1, by: 2).map { (x: numbers[$0], y: numbers[$0 + 1]) }
        #expect(points.count == 4)
        let center = (x: points.map(\.x).reduce(0, +) / 4, y: points.map(\.y).reduce(0, +) / 4)
        #expect(center.x < 512 && center.y < 512, "中心 = \(center)")
        // 斜 45° 緞帶的內緣是 x + y = 常數;肉球最靠近左上的點由各圓的 x + y - r·√2 取得。
        let ribbonInnerEdge = points.map { $0.x + $0.y }.max() ?? 0
        let paw = try Self.asset(Self.beta, "1-paw.svg")
        var pawNearest = Double.infinity
        for circle in try AppIconGeometryTests.elements("circle", in: paw) {
            let cx = try AppIconGeometryTests.attribute("cx", in: circle), cy = try AppIconGeometryTests.attribute("cy", in: circle)
            let radius = try AppIconGeometryTests.attribute("r", in: circle)
            pawNearest = min(pawNearest, cx + cy - radius * 2.0.squareRoot())
        }
        #expect(ribbonInnerEdge + 20 < pawNearest, "緞帶內緣 \(ribbonInnerEdge) 與肉球 \(pawNearest) 太近")
    }

    @Test("肉球只有一種綠色,深色外觀沒有另一組綠色")
    func pawHasNoDarkGreen() throws {
        let paw = try #require(Self.groups(Self.beta).flatMap(Self.layers).first { $0["image-name"] as? String == "1-paw.svg" })
        let specializations = paw["fill-specializations"] as? [[String: Any]] ?? []
        #expect(!specializations.contains { $0["appearance"] as? String == "dark" })
    }

    @Test("tinted 外觀:緞帶白色、文字深色(才讀得出來)")
    func tintedRibbon() throws {
        let layers = try Self.groups(Self.beta).flatMap(Self.layers)
        func tinted(_ name: String) throws -> String {
            let layer = try #require(layers.first { $0["image-name"] as? String == name })
            let specializations = layer["fill-specializations"] as? [[String: Any]] ?? []
            let entry = try #require(specializations.first { $0["appearance"] as? String == "tinted" })
            return try #require((entry["value"] as? [String: Any])?["solid"] as? String)
        }
        #expect(try tinted("2-beta-ribbon.svg") == "srgb:1.00000,1.00000,1.00000,1.00000")
        #expect(try tinted("3-beta-text.svg") != "srgb:1.00000,1.00000,1.00000,1.00000")
    }

    @Test("只有 Beta 建置設定用 AppIconBeta,Debug 與 Release 仍是 AppIcon")
    func buildSettingsPointToBetaIcon() throws {
        let project = try String(contentsOf: Self.root.appending(path: "src/App/Purrdr.xcodeproj/project.pbxproj"), encoding: .utf8)
        let blocks = project.components(separatedBy: "isa = XCBuildConfiguration;").dropFirst()
        var betaIcon = 0
        for block in blocks {
            let body = block.components(separatedBy: "\n\t\t};").first ?? ""
            guard let icon = body.firstMatch(of: /ASSETCATALOG_COMPILER_APPICON_NAME = (\w+);/)?.1 else { continue }
            let name = try #require(body.firstMatch(of: /\n\t\t\tname = (\w+);/)?.1)
            if name == "Beta" {
                #expect(icon == "AppIconBeta", "Beta 設定的圖示 = \(icon)")
                betaIcon += 1
            } else {
                #expect(icon == "AppIcon", "\(name) 設定的圖示 = \(icon)")
            }
        }
        #expect(betaIcon == 1)
    }
}
