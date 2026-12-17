import Foundation
import Testing
import PurrdrCore

/// 全 repo 的綠色只有一個(#1416,ADR-0011):app icon 的 `#6DB19A`;增加對比的 `#175842`(淺)與 `#C6E1D8`(深)保留。
/// 以色碼掃描 src、tests、docs/site 與 app icon(含 Beta)——`#RRGGBB`／`#RGB`、`rgb()`、`0xHH` 三元組與十進位 `Color(red:…)`——
/// 綠色系只允許上面三個;舊主色與已淘汰的綠進禁用清單。這是色碼的唯一守門(取代原本分散在
/// `BrandColorUsageTests`／`GreenUsageTests` 的掃描);用法的結構守門(`BrandSolidUsageTests`、`IconColorUsageTests`)另計。
/// 終端機 ANSI 綠是語意色(`PaneTerminalView.swift`、`XtermPalette`),第三方打包資源(`Resources/`)不在範圍;
/// 單行例外寫 `colorHex:exempt 原因`。
@Suite("綠色色碼守門")
struct ColorHexGuardTests {
    static let allowed: Set<String> = ["6DB19A", "175842", "C6E1D8"]
    /// 不得再出現的舊值(src 與 tests,任何寫法):現行主色的舊淺色值與歷代主色。
    static let retired = ["217A5C", "0B7A5C", "3CCF9E", "075C45", "5DE0B3", "15805F", "258B69", "51A287"]

    static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    struct Scanned {
        var path: String
        var text: String
    }

    /// 守門自己、`GreenUsageTests` 的掃描器樣本(故意寫綠色字面值驗掃描器)、終端機與第三方資源。
    static let thirdPartyOrTerminal = ["/Resources/", "PaneTerminalView.swift", "XtermPalette", "ColorHexGuardTests.swift", "GreenUsageTests.swift"]

    static func files(under folder: String, extensions: Set<String>) -> [Scanned] {
        guard let walker = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil) else { return [] }
        var result: [Scanned] = []
        for case let url as URL in walker where extensions.contains(url.pathExtension) {
            let path = url.path.replacingOccurrences(of: root.path + "/", with: "")
            if thirdPartyOrTerminal.contains(where: { path.contains($0) }) { continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            result.append(Scanned(path: path, text: text))
        }
        return result
    }

    /// 掃描範圍:src(程式與 app icon SVG)、tests、網站。`.derivedData`／`.build` 不在這三個資料夾裡。
    static func scope() -> [Scanned] {
        files(under: "src", extensions: ["swift", "svg", "html", "js", "css"])
            + files(under: "tests", extensions: ["swift"])
            + files(under: "docs/site", extensions: ["html", "css", "svg", "js", "md"])
    }

    static func isGreenish(_ rgb: [Int]) -> Bool {
        rgb.count == 3 && rgb[1] > rgb[0] + 20 && rgb[1] > rgb[2] + 8
    }

    struct Hit {
        var path: String
        var line: Int
        var hex: String
        var rgb: [Int]
    }

    static func rgb(fromHex hex: String) -> [Int] {
        var digits = Array(hex)
        if digits.count == 3 { digits = digits.flatMap { [$0, $0] } }
        return stride(from: 0, to: 6, by: 2).compactMap { Int(String(digits[$0 ..< $0 + 2]), radix: 16) }
    }

    /// 一行裡所有顏色字面值。
    /// `allowsShortHex`:`#RGB` 簡寫只在網站檔案才當色碼(程式與測試裡的 `#384` 是 issue 編號)。
    static func colors(in line: String, allowsShortHex: Bool = false) -> [(hex: String, rgb: [Int])] {
        var found: [(String, [Int])] = []
        for match in line.matches(of: /#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{3})\b/) {
            let hex = String(match.output.1).uppercased()
            if hex.count == 3 && !allowsShortHex { continue }
            found.append((hex.count == 3 ? hex.flatMap { [$0, $0] }.map(String.init).joined() : hex, rgb(fromHex: hex)))
        }
        for match in line.matches(of: /rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/) {
            let values = [match.output.1, match.output.2, match.output.3].compactMap { Int($0) }
            found.append((values.map { String(format: "%02X", $0) }.joined(), values))
        }
        for match in line.matches(of: /red:\s*0x([0-9A-Fa-f]{2})\s*,\s*green:\s*0x([0-9A-Fa-f]{2})\s*,\s*blue:\s*0x([0-9A-Fa-f]{2})/) {
            let values = [match.output.1, match.output.2, match.output.3].compactMap { Int($0, radix: 16) }
            found.append((values.map { String(format: "%02X", $0) }.joined(), values))
        }
        for match in line.matches(of: /red:\s*([01](?:\.\d+)?)\s*,\s*green:\s*([01](?:\.\d+)?)\s*,\s*blue:\s*([01](?:\.\d+)?)/) {
            let values = [match.output.1, match.output.2, match.output.3].compactMap { Double($0) }.map { Int(($0 * 255).rounded()) }
            found.append((values.map { String(format: "%02X", $0) }.joined(), values))
        }
        return found
    }

    static func hits(in files: [Scanned]) -> [Hit] {
        var result: [Hit] = []
        for file in files {
            for (index, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let text = String(line)
                if text.contains("colorHex:exempt") { continue }
                for color in colors(in: text, allowsShortHex: file.path.hasPrefix("docs/site/")) { result.append(Hit(path: file.path, line: index + 1, hex: color.hex, rgb: color.rgb)) }
            }
        }
        return result
    }

    static func report(_ hits: [Hit]) -> String { hits.map { "\($0.path):\($0.line) #\($0.hex)" }.joined(separator: "\n") }

    @Test("綠色系的色碼只有 #6DB19A 與增加對比的 #175842、#C6E1D8(src、tests、網站、app icon)")
    func onlyTheBrandGreen() {
        let files = Self.scope()
        #expect(files.count > 300, "掃描器找不到原始碼")
        #expect(files.contains { $0.path.hasSuffix("AppIconBeta.icon/Assets/1-paw.svg") }, "Beta app icon 要在掃描範圍")
        let bad = Self.hits(in: files).filter { Self.isGreenish($0.rgb) && !Self.allowed.contains($0.hex) }
        #expect(bad.isEmpty, "綠色一律是 #6DB19A(app icon 綠):\n\(Self.report(bad))")
    }

    @Test("舊的綠(#217A5C 與歷代主色)在 src 與 tests 不得出現,任何寫法")
    func retiredGreensAreGone() {
        var violations: [String] = []
        for file in Self.files(under: "src", extensions: ["swift", "json", "html", "js", "svg"]) + Self.files(under: "tests", extensions: ["swift"]) {
            for (index, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let upper = line.uppercased()
                if upper.contains("COLORHEX:EXEMPT") { continue }
                if Self.retired.contains(where: { upper.contains($0) }) { violations.append("\(file.path):\(index + 1)") }
            }
        }
        #expect(violations.isEmpty, "舊綠已淘汰:\n\(violations.joined(separator: "\n"))")
    }

    @Test("核准的三個色碼在 src 的 Swift 只寫在 BrandColor.swift,其他地方取自 BrandColor")
    func brandHexLivesInOnePlace() {
        let files = Self.files(under: "src", extensions: ["swift"]).filter { !$0.path.hasSuffix("src/PurrdrCore/BrandColor.swift") }
        let bad = Self.hits(in: files).filter { Self.allowed.contains($0.hex) }
        #expect(bad.isEmpty, "改用 BrandColor:\n\(Self.report(bad))")
    }

    @Test("掃描器抓得到各種寫法(含 3 位數、rgb()、0xHH、十進位),也分得出綠與非綠")
    func scannerRecognisesForms() {
        let sample = """
        a { color: #217a5c } b { color: #2a8 } c { color: rgb(33, 122, 92) }
        let x = ThemeColor(red: 0x21, green: 0x7A, blue: 0x5C); let y = Color(red: 0.13, green: 0.48, blue: 0.36)
        let z = "#D70015"
        """
        let all = Self.hits(in: [Scanned(path: "docs/site/s.html", text: sample)])
        #expect(Self.hits(in: [Scanned(path: "src/a.swift", text: "// #384 與 #1553")]).isEmpty, "issue 編號不是色碼")
        #expect(all.count == 6)
        #expect(all.filter { Self.isGreenish($0.rgb) }.count == 5)
        #expect(Self.colors(in: "#6DB19A").first?.hex == "6DB19A")
    }
}
