import Foundation
import Testing
import PurrdrCore
@testable import PurrdrDesign

/// App 圖示(AppIcon.icon)的光學置中與主色那一對綠(#280,ADR-0011;定義見 DESIGN.md)。
@Suite("App 圖示")
struct AppIconGeometryTests {
    static let opticalCenter = (x: 526.0, y: 505.0)
    static let tolerance = 4.0

    struct Bounds {
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        var center: (x: Double, y: Double) { ((minX + maxX) / 2, (minY + maxY) / 2) }

        mutating func include(x: Double, y: Double) {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }

        mutating func include(_ other: Bounds) {
            include(x: other.minX, y: other.minY); include(x: other.maxX, y: other.maxY)
        }
    }

    static let iconFolder = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "src/App/Purrdr/AppIcon.icon")

    static func svg(_ name: String) throws -> String {
        try String(contentsOf: iconFolder.appending(path: "Assets/\(name)"), encoding: .utf8)
    }

    static func attribute(_ name: String, in element: Substring) throws -> Double {
        let match = try #require(element.firstMatch(of: try Regex<(Substring, Substring)>(" \(name)=\"(-?[0-9.]+)\"")))
        return try #require(Double(match.1))
    }

    static func elements(_ tag: String, in svg: String) throws -> [Substring] {
        svg.matches(of: try Regex<Substring>("<\(tag) [^>]*>")).map(\.output)
    }

    static func circleBounds(in svg: String) throws -> Bounds {
        var bounds = Bounds()
        for circle in try elements("circle", in: svg) {
            let centerX = try attribute("cx", in: circle), centerY = try attribute("cy", in: circle)
            let radius = try attribute("r", in: circle)
            bounds.include(x: centerX - radius, y: centerY - radius)
            bounds.include(x: centerX + radius, y: centerY + radius)
        }
        return bounds
    }

    static func rectBounds(in svg: String) throws -> Bounds {
        var bounds = Bounds()
        for rect in try elements("rect", in: svg) {
            let originX = try attribute("x", in: rect), originY = try attribute("y", in: rect)
            bounds.include(x: originX, y: originY)
            bounds.include(x: originX + (try attribute("width", in: rect)), y: originY + (try attribute("height", in: rect)))
        }
        return bounds
    }

    /// 路徑的控制點界限(尾巴只用絕對座標的 M／Q 指令)。
    static func pathBounds(in svg: String) throws -> Bounds {
        var bounds = Bounds()
        for path in try elements("path", in: svg) {
            let data = try #require(path.firstMatch(of: /d="([^"]*)"/)).1
            let numbers = data.matches(of: /-?[0-9.]+/).compactMap { Double($0.output) }
            for index in stride(from: 0, to: numbers.count - 1, by: 2) {
                bounds.include(x: numbers[index], y: numbers[index + 1])
            }
        }
        return bounds
    }

    @Test("貓掌外框中心在光學中心 (526, 505) ±4")
    func pawIsOpticallyCentered() throws {
        let paw = try Self.svg("1-paw.svg")
        var bounds = try Self.circleBounds(in: paw)
        bounds.include(try Self.rectBounds(in: paw))
        bounds.include(try Self.pathBounds(in: paw))
        #expect(abs(bounds.center.x - Self.opticalCenter.x) <= Self.tolerance, "外框中心 x = \(bounds.center.x)")
        #expect(abs(bounds.center.y - Self.opticalCenter.y) <= Self.tolerance, "外框中心 y = \(bounds.center.y)")
    }

    @Test("圖示只有貓掌一個圖層，沒有打字點")
    func iconHasOnlyPawLayer() throws {
        let data = try Data(contentsOf: Self.iconFolder.appending(path: "icon.json"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let layers = (root["groups"] as? [[String: Any]] ?? []).flatMap { $0["layers"] as? [[String: Any]] ?? [] }
        #expect(layers.compactMap { $0["image-name"] as? String } == ["1-paw.svg"])
        let assets = try FileManager.default.contentsOfDirectory(atPath: Self.iconFolder.appending(path: "Assets").path)
        #expect(assets.sorted() == ["1-paw.svg"], "資產 = \(assets)")
    }

    @Test("貓掌淺色與深色外觀都是 #6DB19A(BrandColor.dark,#1376):SVG 填深色綠,深色外觀指定同一個綠")
    func pawUsesBrandDarkGreen() throws {
        let fill = try #require(try Self.svg("1-paw.svg").firstMatch(of: /<g fill="(#[0-9A-Fa-f]{6})"/)).1
        #expect(ThemeColor(hex: String(fill)) == ThemeColor(red: BrandColor.dark.red, green: BrandColor.dark.green, blue: BrandColor.dark.blue), "SVG 填色 = \(fill)")
        let data = try Data(contentsOf: Self.iconFolder.appending(path: "icon.json"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let layers = (root["groups"] as? [[String: Any]] ?? []).flatMap { $0["layers"] as? [[String: Any]] ?? [] }
        let paw = try #require(layers.first { $0["image-name"] as? String == "1-paw.svg" })
        let specializations = paw["fill-specializations"] as? [[String: Any]] ?? []
        let dark = try #require(specializations.first { $0["appearance"] as? String == "dark" })
        let solid = try #require((dark["value"] as? [String: Any])?["solid"] as? String)
        let parts = solid.replacingOccurrences(of: "srgb:", with: "").split(separator: ",").compactMap { Double($0) }
        let components = try #require(parts.count == 4 ? parts : nil)
        let expected = [BrandColor.dark.red, BrandColor.dark.green, BrandColor.dark.blue].map { Double($0) / 255 }
        for (actual, want) in zip(components, expected) { #expect(abs(actual - want) < 0.001, "深色外觀的色 = \(solid)") }
    }
}
