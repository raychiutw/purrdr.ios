import Foundation
import PurrdrTestSupport
import Synchronization
import Testing
import PurrdrCore
@testable import PurrdrDesign

/// 全 repo 的綠色只有一個(#1416,ADR-0011):app icon 的綠,另保留增加對比的淺、深兩個值;色值取自色票表格。
/// 守門以 **RGB 值**比對綠色清單,不比對字面,所以與寫法無關:`#RRGGBB`／`#RGB`(網站)、`rgb()`、`0xRRGGBB`(含底線 `0x21_7A_5C`、
/// 8 位 `0xAARRGGBB`／`0xRRGGBBAA` 兩種讀法都檢)、`red: 0x.., green: 0x.., blue: 0x..`(含 json 多行)、十進位 `red: 33, green: 122, blue: 92`、
/// 分數 `red: 0.13`、除法 `red: 33/255`,以及 icon.json 的 `srgb:`。範圍:src(含 json)、tests、docs/site、DESIGN.md 與 app icon(含 Beta);
/// 舊主色與已淘汰的綠進禁用清單。這是色碼的唯一守門(用法的結構守門 `BrandSolidUsageTests`、`IconColorUsageTests` 另計)。
///
/// **範圍外(有意不掃)**:HSB／`Color(hue:saturation:brightness:)`、CSS `hsl()` 與色名(`.green`、`lime`)。原因:它們不是 RGB 數值,
/// 無法用同一份綠色清單比對;app 的系統色名由 `GreenUsageTests`、`ChatColorUsageTests` 的 token 守門,而 app 與網站都沒有用 HSB／hsl 寫色。
/// 終端機 ANSI 綠(`PaneTerminalView.swift`、`XtermPalette`、`TerminalColorScheme.swift`)與第三方打包資源(`Resources/`)也不在範圍。
///
/// **例外都是結構化的**:(1) 流量圖 Wi-Fi(使用者 2026-12-18 決定)只放行 `BrandColor.swift` 裡同時含 `static let dataUsageWifi: RGB =`
/// 的那一行;(2) 以「整檔」列出的語意色表(`fileExceptions`,附理由,測試確認檔內只有那一個型別、不會被塞進別的顏色);(3) 禁用清單常數與掃描器
/// 樣本行以 `colorHex:exempt` 單行標註。守門自己的檔案也受掃描。
@Suite("綠色色碼守門")
struct ColorHexGuardTests {
    /// 允許清單由色票表格推出(#1595),改主色或 `accent-text` 不用跟著改這裡。
    /// 主色:`accent-tint` 與 `brand-solid` 的值(任何檔案都可以寫)。
    static let allowed = greens([.accentTint, .brandSolid])
    /// 其他綠只准寫在色票單一來源:`accent-text`(含沿用它的 `status-working`)、`avatar-3`、行動網路的系統綠約值。
    static let paletteOnly = greens([.accentText, .avatar3, .dataUsageCellular]).subtracting(allowed)

    static func greens(_ tokens: [Token]) -> Set<String> {
        var result: Set<String> = []
        for token in tokens {
            for shade in [token.shade, token.elevatedShade] {
                for value in [shade.light, shade.dark, shade.lightHighContrast, shade.darkHighContrast]
                where isGreenish([Int(value.red), Int(value.green), Int(value.blue)]) {
                    result.insert(String(value.hex.dropFirst()))
                }
            }
        }
        return result
    }

    /// 允許的主色換各種寫法(值取自表格,原始碼不寫死)。
    static let brandNotations: [String] = {
        let value = Token.brandSolid.shade.light
        let (r, g, b) = (Int(value.red), Int(value.green), Int(value.blue))
        let hex = String(value.hex.dropFirst())
        return [
            "let c = 0x" + hex, "let c = 0x\(hex.prefix(2))_\(hex.dropFirst(2).prefix(2))_\(hex.suffix(2))", "let c = 0xFF" + hex,
            "let c = ThemeColor(red: \(r), green: \(g), blue: \(b))", "let c = Color(red: \(r)/255, green: \(g)/255, blue: \(b)/255)",
        ]
    }()

    static let palettePath = "src/PurrdrDesign/TokenTable.swift"

    /// 這個綠色出現在這個檔案是不是允許的。
    static func isAllowed(_ hex: String, in path: String) -> Bool {
        allowed.contains(hex) || path == palettePath && paletteOnly.contains(hex)
    }
    /// 不得再出現的舊值(src 與 tests,任何寫法):現行主色的舊淺色值與歷代主色。
    static let retired = ["217A5C", "0B7A5C", "3CCF9E", "075C45", "5DE0B3", "15805F", "258B69", "51A287"]  // colorHex:exempt 禁用清單常數

    /// 唯一的具名例外:流量圖 Wi-Fi 淺色(使用者 2026-12-18 決定)。同一個檔案、同時含這段宣告的那一行才放行。
    static let wifiExceptionHex = "217A5C"  // colorHex:exempt 掃描器樣本
    static let wifiExceptionPath = "src/PurrdrDesign/BrandColor.swift"
    static let wifiExceptionDeclaration = "static let dataUsageWifi: RGB ="
    /// 以**整檔**列出的語意色表例外(相對路徑、檔內唯一的型別、理由);不是放行某種寫法:
    /// - `MermaidNamedColors`:把使用者 Mermaid 圖裡的 CSS 具名色(`green`、`lime`…)轉成 RGB 的對照表,是解析資料、不是 app 畫的顏色。
    static let fileExceptions: [(path: String, declaration: String)] = [
        ("src/PurrdrCore/MermaidNamedColors.swift", "enum MermaidNamedColors"),
    ]

    /// 檔案最上層(第 0 欄)的宣告,例如 `["enum MermaidNamedColors"]`;import、註解、`#if`、右括號不算。
    static func topLevelDeclarations(of text: String) -> [String] {
        let keywords: Set<String> = ["enum", "struct", "class", "actor", "extension", "protocol", "typealias", "func", "let", "var"]
        let modifiers: Set<String> = ["public", "internal", "private", "fileprivate", "package", "final", "indirect", "nonisolated", "static"]
        var result: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let first = line.first, !first.isWhitespace, !"}])/*#".contains(first), !line.hasPrefix("import ") else { continue }
            let tokens = line.split(whereSeparator: { " :{(<=".contains($0) }).map(String.init)
                .filter { !$0.hasPrefix("@") && !modifiers.contains($0) }
            if let keyword = tokens.first, keywords.contains(keyword), tokens.count > 1 { result.append("\(keyword) \(tokens[1])") }
            else { result.append(String(line)) }
        }
        return result
    }

    static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    struct Scanned: Sendable {
        var path: String
        var text: String
    }

    /// 終端機與第三方資源。
    static let thirdPartyOrTerminal = ["/Resources/", "PaneTerminalView.swift", "XtermPalette", "TerminalColorScheme.swift"]

    private static let fileCache = Mutex<[String: [Scanned]]>([:])

    /// 同一進程內每個「資料夾 × 副檔名」只讀一次:好幾條守門掃同一批檔案。
    static func files(under folder: String, extensions: Set<String>) -> [Scanned] {
        let key = "\(folder)|\(extensions.sorted().joined(separator: ","))"
        if let cached = fileCache.withLock({ $0[key] }) { return cached }
        let loaded = load(under: folder, extensions: extensions)
        fileCache.withLock { $0[key] = loaded }
        return loaded
    }

    private static func load(under folder: String, extensions: Set<String>) -> [Scanned] {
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

    /// 掃描範圍:src(程式、app icon SVG 與 json〔`icon.json`、`Contents.json`〕)、tests、網站、DESIGN.md。`.derivedData`／`.build` 不在這些路徑裡。
    static func scope() -> [Scanned] {
        var result = files(under: "src", extensions: ["swift", "svg", "html", "js", "css", "json"])
            + files(under: "tests", extensions: ["swift"])
            + files(under: "docs/site", extensions: ["html", "css", "svg", "js", "md"])
        if let text = try? String(contentsOf: root.appending(path: "DESIGN.md"), encoding: .utf8) {
            result.append(Scanned(path: "DESIGN.md", text: text))
        }
        return result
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

    /// 一行裡可能有哪幾種寫法。快篩是單趟位元組掃描(Debug 建置下 Swift Regex 每行都跑要 80 秒,#1476、#1625):
    /// 每條正規式只在它必定含有的字樣出現時才跑。
    struct ColorMarkers {
        /// `#` 後接至少 3 個十六進位字元(`#expect`、`#1` 這類不算)。
        var hash = false
        /// `rgb(` 或 `rgba(`。
        var rgb = false
        /// `0x` 後接十六進位字元。
        var integer = false
        /// `red:`。
        var labelled = false
        var any: Bool { hash || rgb || integer || labelled }
    }

    static func colorMarkers(in line: String) -> ColorMarkers {
        func isHex(_ b: UInt8) -> Bool { (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66) }
        var line = line
        return line.withUTF8 { bytes in
            var markers = ColorMarkers()
            let count = bytes.count
            var index = 0
            while index < count {
                let byte = bytes[index]
                if byte == UInt8(ascii: "#") {
                    if index + 3 < count, isHex(bytes[index + 1]), isHex(bytes[index + 2]), isHex(bytes[index + 3]) { markers.hash = true }
                } else if byte == UInt8(ascii: "0") {
                    if index + 2 < count, bytes[index + 1] == UInt8(ascii: "x"), isHex(bytes[index + 2]) { markers.integer = true }
                } else if byte == UInt8(ascii: "r"), index + 3 < count {
                    if bytes[index + 1] == UInt8(ascii: "e"), bytes[index + 2] == UInt8(ascii: "d"), bytes[index + 3] == UInt8(ascii: ":") {
                        markers.labelled = true
                    }
                    if bytes[index + 1] == UInt8(ascii: "g"), bytes[index + 2] == UInt8(ascii: "b"),
                       bytes[index + 3] == UInt8(ascii: "(") || bytes[index + 3] == UInt8(ascii: "a") {
                        markers.rgb = true
                    }
                }
                index += 1
            }
            return markers
        }
    }

    // 正規式只建一次:Debug 版每次呼叫都重新解析正規式(掃全 repo 時佔滿 CPU,見 `colors(in:)` 的快篩說明)。
    nonisolated(unsafe) static let hashHexPattern = /#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{3})\b/
    nonisolated(unsafe) static let rgbPattern = /rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/
    nonisolated(unsafe) static let lineCommentPattern = /(^|\s)\/\//
    nonisolated(unsafe) static let integerPattern = /\b0x([0-9A-Fa-f](?:_?[0-9A-Fa-f]){7}|[0-9A-Fa-f](?:_?[0-9A-Fa-f]){5})\b/
    nonisolated(unsafe) static let labelledPattern: Regex<AnyRegexOutput> = {
        let number = #"([0-9]+(?:\.[0-9]+)?)(?:\s*/\s*([0-9]+(?:\.[0-9]+)?))?"#
        return try! Regex(#"red:\s*"# + number + #"\s*,\s*green:\s*"# + number + #"\s*,\s*blue:\s*"# + number)
    }()
    nonisolated(unsafe) static let multilineHexPattern = /"?red"?\s*:\s*"?0x([0-9A-Fa-f]{2})"?\s*,\s*"?green"?\s*:\s*"?0x([0-9A-Fa-f]{2})"?\s*,\s*"?blue"?\s*:\s*"?0x([0-9A-Fa-f]{2})/
    nonisolated(unsafe) static let srgbPattern = /srgb:([0-9.]+),([0-9.]+),([0-9.]+),[0-9.]+/

    /// 一行裡所有顏色字面值。
    /// `allowsShortHex`:`#RGB` 簡寫只在網站檔案才當色碼(程式與測試裡的 `#384` 是 issue 編號)。
    static func colors(in line: String, allowsShortHex: Bool = false) -> [(hex: String, rgb: [Int])] {
        // 快篩見 `colorMarkers(in:)`。
        let markers = colorMarkers(in: line)
        guard markers.any else { return [] }
        var found: [(String, [Int])] = []
        for match in markers.hash ? line.matches(of: Self.hashHexPattern) : [] {
            let hex = String(match.output.1).uppercased()
            if hex.count == 3 && !allowsShortHex { continue }
            found.append((hex.count == 3 ? hex.flatMap { [$0, $0] }.map(String.init).joined() : hex, rgb(fromHex: hex)))
        }
        for match in markers.rgb ? line.matches(of: Self.rgbPattern) : [] {
            let values = [match.output.1, match.output.2, match.output.3].compactMap { Int($0) }
            found.append((values.map { String(format: "%02X", $0) }.joined(), values))
        }
        // 整數與標籤寫法只看程式碼、不看行尾註解(註解裡的 `0x8BADF00D`、CRC 標準值是說明文字,不是顏色);`#RRGGBB` 與 `rgb()` 連註解都掃。
        guard markers.integer || markers.labelled else { return found }
        let code = !line.containsBytes("//") ? line : line.firstMatch(of: Self.lineCommentPattern).map { String(line[..<$0.range.lowerBound]) } ?? line
        // 整數寫法:`0xRRGGBB`、底線 `0x21_7A_5C`、8 位 `0xAARRGGBB`／`0xRRGGBBAA`(兩種讀法都檢)。
        for match in markers.integer ? code.matches(of: Self.integerPattern) : [] {
            let hex = String(match.output.1).replacingOccurrences(of: "_", with: "").uppercased()
            if hex.count == 6 {
                found.append((hex, rgb(fromHex: hex)))
            } else {
                for offset in [0, 2] {  // RRGGBBAA、AARRGGBB
                    let part = String(hex.dropFirst(offset).prefix(6))
                    found.append((part, rgb(fromHex: part)))
                }
            }
        }
        // 標籤三元組:十進位整數 `red: 33, green: 122, blue: 92`、分數 `red: 0.13`、除法 `red: 33 / 255`。
        for match in markers.labelled ? code.matches(of: Self.labelledPattern) : [] {
            let parts = (1 ... 6).map { match.output[$0].substring.map(String.init) }
            let pairs = [(parts[0], parts[1]), (parts[2], parts[3]), (parts[4], parts[5])]
            let raws = pairs.compactMap { $0.0.flatMap(Double.init) }
            guard raws.count == 3 else { continue }
            let divided = pairs.map { $0.1.flatMap(Double.init) }
            let unitRange = divided.allSatisfy { $0 == nil } && raws.allSatisfy { $0 <= 1 }
            let values: [Int] = (0 ..< 3).map { index in
                let value = divided[index].map { raws[index] / $0 * 255 } ?? (unitRange ? raws[index] * 255 : raws[index])
                return min(255, max(0, Int(value.rounded())))
            }
            found.append((values.map { String(format: "%02X", $0) }.joined(), values))
        }
        return found
    }

    /// 跨行的寫法(Swift 的 `red: 0x.., green: 0x.., blue: 0x..`、Asset 的 `"red": "0x.."` 分行,icon.json 的 `srgb:r,g,b,a`)。
    static func multilineColors(in text: String) -> [(offset: Int, hex: String, rgb: [Int])] {
        var found: [(Int, String, [Int])] = []
        guard text.containsBytes("red") || text.containsBytes("srgb") else { return [] }  // 快篩,理由見 `colors(in:)`
        func line(of index: String.Index) -> Int { text[..<index].filter { $0 == "\n" }.count + 1 }
        for match in text.matches(of: Self.multilineHexPattern) {
            let values = [match.output.1, match.output.2, match.output.3].compactMap { Int($0, radix: 16) }
            found.append((line(of: match.range.lowerBound), values.map { String(format: "%02X", $0) }.joined(), values))
        }
        for match in text.matches(of: Self.srgbPattern) {
            let values = [match.output.1, match.output.2, match.output.3].compactMap { Double($0) }.map { Int(($0 * 255).rounded()) }
            found.append((line(of: match.range.lowerBound), values.map { String(format: "%02X", $0) }.joined(), values))
        }
        return found
    }

    /// 唯一的具名例外:只在 `BrandColor.swift`、且同一行是 Wi-Fi 的宣告(註解或別行提到 token 名不算)。
    static func isNamedException(_ hit: Hit, lineText: String) -> Bool {
        hit.hex == wifiExceptionHex && hit.path == wifiExceptionPath && lineText.contains(wifiExceptionDeclaration)
    }

    static func hits(in files: [Scanned], applyingException: Bool = true) -> [Hit] {
        var result: [Hit] = []
        let exemptFiles = Set(fileExceptions.map(\.path))
        for file in files {
            if applyingException && exemptFiles.contains(file.path) { continue }
            let lines = file.text.byteLines
            var candidates: [Hit] = []
            for (index, text) in lines.enumerated() {
                for color in colors(in: text, allowsShortHex: file.path.hasPrefix("docs/site/")) {
                    candidates.append(Hit(path: file.path, line: index + 1, hex: color.hex, rgb: color.rgb))
                }
            }
            for color in multilineColors(in: file.text) { candidates.append(Hit(path: file.path, line: color.offset, hex: color.hex, rgb: color.rgb)) }
            for hit in candidates {
                let text = lines[hit.line - 1]
                if text.containsBytes("colorHex:exempt") { continue }
                if applyingException && isNamedException(hit, lineText: text) { continue }
                result.append(hit)
            }
        }
        return result
    }

    static func report(_ hits: [Hit]) -> String { hits.map { "\($0.path):\($0.line) #\($0.hex)" }.joined(separator: "\n") }

    @Test("綠色系的色碼只有主色與它的增加對比值(src、tests、網站、DESIGN.md、app icon;例外只有色票的具名 token 與流量圖 Wi-Fi)")
    func onlyTheBrandGreen() {
        let files = Self.scope()
        #expect(files.count > 300, "掃描器找不到原始碼")
        #expect(files.contains { $0.path.hasSuffix("AppIconBeta.icon/Assets/1-paw.svg") }, "Beta app icon 要在掃描範圍")
        for required in ["AppIcon.icon/icon.json", "AccentColor.colorset/Contents.json", "DESIGN.md", "tests/PurrdrFeaturesTests/ColorHexGuardTests.swift"] {
            #expect(files.contains { $0.path.hasSuffix(required) }, "\(required) 要在掃描範圍")
        }
        let bad = Self.hits(in: files).filter { Self.isGreenish($0.rgb) && !Self.isAllowed($0.hex, in: $0.path) }
        #expect(bad.isEmpty, "綠色一律是主色(app icon 綠):\n\(Self.report(bad))")
    }

    @Test("舊的綠(舊主色與歷代主色)在 src 與 tests 不得出現,任何寫法;唯一例外是流量圖 Wi-Fi 的具名色")
    func retiredGreensAreGone() {
        var violations: [String] = []
        for file in Self.files(under: "src", extensions: ["swift", "json", "html", "js", "svg"]) + Self.files(under: "tests", extensions: ["swift"]) {
            // 快篩:整個檔案(轉大寫一次)沒有任何淘汰的綠,就不逐行轉大寫(逐行做要好幾秒,#1625)。
            let whole = file.text.uppercased()
            let present = Self.retired.filter { whole.containsBytes($0) }
            if present.isEmpty { continue }
            for (index, line) in file.text.byteLines.enumerated() {
                let upper = line.uppercased()
                if upper.containsBytes("COLORHEX:EXEMPT") { continue }
                let found = present.filter { upper.containsBytes($0) }
                let named = Hit(path: file.path, line: index + 1, hex: Self.wifiExceptionHex, rgb: [])
                if found == [Self.wifiExceptionHex], Self.isNamedException(named, lineText: String(line)) { continue }
                if !found.isEmpty { violations.append("\(file.path):\(index + 1)") }
            }
        }
        #expect(violations.isEmpty, "舊綠已淘汰:\n\(violations.joined(separator: "\n"))")
    }

    @Test("主色的色碼在 src 的 Swift 只寫在 BrandColor.swift,其他地方取自 BrandColor")
    func brandHexLivesInOnePlace() {
        let files = Self.files(under: "src", extensions: ["swift"]).filter { !$0.path.hasSuffix("src/PurrdrDesign/BrandColor.swift") }
        let bad = Self.hits(in: files).filter { Self.allowed.contains($0.hex) }
        #expect(bad.isEmpty, "改用 BrandColor:\n\(Self.report(bad))")
    }

    @Test("色票才能寫的綠只在色票單一來源放行,別的地方照擋")
    func paletteGreensAreScopedToPalette() {
        #expect(!Self.paletteOnly.isEmpty)
        for hex in Self.paletteOnly {
            let line = "let c = 0x" + hex
            for (path, allowed) in [(Self.palettePath, true), ("src/PurrdrFeatures/A.swift", false), ("DESIGN.md", false)] {
                let hits = Self.hits(in: [Scanned(path: path, text: line)])
                #expect(hits.count == 1, "\(path) \(hex)")
                #expect(hits.allSatisfy { Self.isAllowed($0.hex, in: $0.path) } == allowed, "\(path) \(hex)")
            }
        }
    }

    @Test("整檔例外:檔案存在、檔內最上層只有那一個型別(不會被塞進別的顏色),整檔不被掃描,別的檔案同名型別不放行")
    func fileExceptionsAreStructural() throws {
        for entry in Self.fileExceptions {
            let text = try String(contentsOf: Self.root.appending(path: entry.path), encoding: .utf8)
            #expect(Self.topLevelDeclarations(of: text) == [entry.declaration], "\(entry.path) 最上層宣告 \(Self.topLevelDeclarations(of: text))")
            #expect(!text.contains("colorHex:exempt"), "整檔例外不另用單行例外")
        }
        let sample = "enum MermaidNamedColors {\n    let a = 0x2F5F00\n}"  // colorHex:exempt 掃描器樣本
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrCore/MermaidNamedColors.swift", text: sample)]).isEmpty)
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrCore/Other.swift", text: sample)]).count == 1, "別的檔案同名型別不放行")
        // 日後把別的宣告塞進例外檔,最上層宣告就不再等於預期
        #expect(Self.topLevelDeclarations(of: sample + "\nstruct Sneaky {}") == ["enum MermaidNamedColors", "struct Sneaky"])
    }

    @Test("寫法無關:同一個舊綠(RGB 值 33,122,92)換各種寫法都被抓到", arguments: [
        "let c = 0x217A5C",  // colorHex:exempt 掃描器樣本
        "let c = 0x21_7A_5C",  // colorHex:exempt 掃描器樣本
        "let c = 0xFF217A5C",  // colorHex:exempt 掃描器樣本
        "let c = 0x217A5CFF",  // colorHex:exempt 掃描器樣本
        "let c = ThemeColor(red: 33, green: 122, blue: 92)",  // colorHex:exempt 掃描器樣本
        "let c = Color(red: 33/255, green: 122/255, blue: 92/255)",  // colorHex:exempt 掃描器樣本
        "let c = Color(red: 33 / 255, green: 122 / 255, blue: 92 / 255)",  // colorHex:exempt 掃描器樣本
        "let c = Color(red: 0.12941, green: 0.47843, blue: 0.36078)",  // colorHex:exempt 掃描器樣本
        "let c = ThemeColor(red: 0x21, green: 0x7A, blue: 0x5C)",  // colorHex:exempt 掃描器樣本
        "let c = \"#217A5C\"",  // colorHex:exempt 掃描器樣本
    ])
    func sameGreenInAnyNotationIsCaught(line: String) {
        let hits = Self.hits(in: [Scanned(path: "src/PurrdrFeatures/A.swift", text: line)])
        #expect(hits.contains { $0.rgb == [33, 122, 92] && Self.isGreenish($0.rgb) }, "\(line) → \(hits.map(\.rgb))")
    }

    @Test("寫法無關:允許的主色換寫法不算違規", arguments: brandNotations)
    func allowedGreenInAnyNotationIsRecognised(line: String) {
        let hits = Self.hits(in: [Scanned(path: "src/PurrdrFeatures/A.swift", text: line)])
        #expect(hits.contains { Self.allowed.contains($0.hex) }, "\(line) → \(hits.map(\.hex))")
        #expect(hits.filter { Self.isGreenish($0.rgb) && !Self.allowed.contains($0.hex) }.isEmpty)
    }

    @Test("整數寫法的非綠色(紅 0xD70015)被掃到但不判為綠")
    func nonGreenIntegerIsNotGreen() {
        let hits = Self.hits(in: [Scanned(path: "src/PurrdrFeatures/A.swift", text: "let c = 0xD70015")])
        #expect(hits.map(\.hex) == ["D70015"])
        #expect(hits.allSatisfy { !Self.isGreenish($0.rgb) })
    }

    @Test("掃描器抓得到各種寫法(含 3 位數、rgb()、0xHH、十進位),也分得出綠與非綠")
    func scannerRecognisesForms() {
        let sample = [
            "a { color: " + "#217a" + "5c } b { color: #2a8 } c { color: rgb(33, 122, 92) }",  // colorHex:exempt 掃描器樣本
            "let x = ThemeColor(red: 0x21, green: 0x7A, blue: 0x5C); let y = Color(red: 0.13, green: 0.48, blue: 0.36)",  // colorHex:exempt 掃描器樣本
            "let z = \"#D70015\"",
        ].joined(separator: "\n")
        let all = Self.hits(in: [Scanned(path: "docs/site/s.html", text: sample)])
        #expect(Self.hits(in: [Scanned(path: "src/a.swift", text: "// #384 與 #1553")]).isEmpty, "issue 編號不是色碼")
        #expect(all.count == 6)
        #expect(all.filter { Self.isGreenish($0.rgb) }.count == 5)
        #expect(Self.colors(in: "#3366CC").first?.hex == "3366CC")
        let json = "{ \"red\": \"0x21\",\n \"green\": \"0x7A\",\n \"blue\": \"0x5C\" }"  // colorHex:exempt 掃描器樣本
        #expect(Self.hits(in: [Scanned(path: "src/x.json", text: json)]).map(\.hex) == ["217A5C"], "json 的多行寫法")  // colorHex:exempt 掃描器樣本
        #expect(Self.hits(in: [Scanned(path: "src/i.json", text: "\"solid\": \"srgb:0.12941,0.47843,0.36078,1.00000\"")]).map(\.hex) == ["217A5C"], "icon.json 的 srgb")  // colorHex:exempt 掃描器樣本
    }

    @Test("Wi-Fi 具名例外只放行 BrandColor.swift 裡那一行宣告;註解、別行、別的檔案同一個色碼仍紅")
    func namedExceptionIsNarrow() {
        let declaration = "static let dataUsageWifi: RGB = 0x217A5C"  // colorHex:exempt 掃描器樣本
        func count(_ path: String, _ text: String) -> Int { Self.hits(in: [Scanned(path: path, text: text)]).count }
        #expect(count("src/PurrdrDesign/BrandColor.swift", declaration) == 0)
        #expect(count("src/PurrdrFeatures/Other.swift", declaration) == 1, "別的檔案")
        #expect(count("src/PurrdrDesign/BrandColor.swift", "let other = ThemeColor(red: 0x21, green: 0x7A, blue: 0x5C)") == 1, "同檔案但不是那個宣告")  // colorHex:exempt 掃描器樣本
        #expect(count("src/PurrdrDesign/BrandColor.swift", "// dataUsageWifi #217A5C") == 1, "註解提到 token 名不放行")  // colorHex:exempt 掃描器樣本
        #expect(count("DESIGN.md", "dataUsageWifi `#217A5C`") == 1, "DESIGN.md 沒有例外")  // colorHex:exempt 掃描器樣本
    }
}
