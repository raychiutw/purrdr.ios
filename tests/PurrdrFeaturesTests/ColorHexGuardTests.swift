import Foundation
import Testing
import PurrdrCore

/// 全 repo 的綠色只有一個(#1416,ADR-0011):app icon 的 `#6DB19A`;增加對比的 `#175842`(淺)與 `#C6E1D8`(深)保留。
/// **唯一的具名例外**:流量圖 Wi-Fi 的淺色深綠(使用者 2026-12-18 決定),只放行 `BrandColor.swift` 裡 `dataUsageWifi` 那一行
/// (與 DESIGN.md 裡提到 `dataUsageWifi` 的行);別處出現同一個色碼一律紅。流量圖行動網路是系統綠(語意色,沒有色碼)。
/// 以色碼掃描 src(含 json)、tests、docs/site、DESIGN.md 與 app icon(含 Beta)——`#RRGGBB`／`#RGB`、`rgb()`、`0xHH` 三元組(含 json 的多行寫法)、
/// icon.json 的 `srgb:` 與十進位 `Color(red:…)`——綠色系只允許上面三個;舊主色與已淘汰的綠進禁用清單。這是色碼的唯一守門(取代原本分散在
/// `BrandColorUsageTests`／`GreenUsageTests` 的掃描);用法的結構守門(`BrandSolidUsageTests`、`IconColorUsageTests`)另計。
/// 終端機 ANSI 綠是語意色(`PaneTerminalView.swift`、`XtermPalette`),第三方打包資源(`Resources/`)不在範圍;
/// 守門自己的檔案也受掃描,只有明確標註的禁用清單常數與樣本行可用單行例外 `colorHex:exempt 原因`。
@Suite("綠色色碼守門")
struct ColorHexGuardTests {
    static let allowed: Set<String> = ["6DB19A", "175842", "C6E1D8"]
    /// 不得再出現的舊值(src 與 tests,任何寫法):現行主色的舊淺色值與歷代主色。
    static let retired = ["217A5C", "0B7A5C", "3CCF9E", "075C45", "5DE0B3", "15805F", "258B69", "51A287"]  // colorHex:exempt 禁用清單常數

    /// 唯一的具名例外:流量圖 Wi-Fi 淺色(使用者 2026-12-18 決定)。路徑加 token 名一起比對。
    static let wifiExceptionHex = "217A5C"  // colorHex:exempt 掃描器樣本
    static let wifiExceptionToken = "dataUsageWifi"
    /// 以**整個型別**列出的例外(相對路徑加型別名,附理由),不是放行整數寫法:
    /// - `CodeSyntaxPalette`:程式碼上色的語意色(函式名稱等),與 spec 排除的 highlight.js 主題同類,不是 app 的品牌色。
    /// - `MermaidSVGConverter`:把使用者 Mermaid 圖裡的 CSS 具名色(`green`、`lime`…)轉成 RGB 的對照表,是解析資料、不是 app 畫的顏色。
    static let typeExceptions: [(path: String, type: String)] = [
        ("src/PurrdrFeatures/CodeSyntaxPalette.swift", "CodeSyntaxPalette"),
        ("src/PurrdrCore/MermaidSVGParser.swift", "MermaidSVGConverter"),
    ]

    /// 型別宣告到對應右大括號的行範圍(1 起算);找不到宣告回 nil(找不到就守門紅,見 `typeExceptionsExist`)。
    static func lineRange(ofType name: String, in lines: [String]) -> ClosedRange<Int>? {
        guard let start = lines.firstIndex(where: { $0.contains(try! Regex(#"\b(enum|struct|class|actor)\s+"# + name + #"\b"#)) }) else { return nil }
        var depth = 0
        var opened = false
        for index in start ..< lines.count {
            for character in lines[index] {
                if character == "{" { depth += 1; opened = true }
                if character == "}" { depth -= 1 }
            }
            if opened && depth == 0 { return (start + 1) ... (index + 1) }
        }
        return nil
    }

    static let wifiExceptionPaths: Set<String> = ["src/PurrdrCore/BrandColor.swift", "DESIGN.md"]

    static let root = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    struct Scanned {
        var path: String
        var text: String
    }

    /// 終端機與第三方資源。
    static let thirdPartyOrTerminal = ["/Resources/", "PaneTerminalView.swift", "XtermPalette"]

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
        // 整數寫法 `0xRRGGBB`(例如 `pair(0xA3158F, …)`、`[String: UInt32]` 色表),與寫法無關一律掃。
        for match in line.matches(of: /\b0x([0-9A-Fa-f]{6})\b/) {
            let hex = String(match.output.1).uppercased()
            found.append((hex, rgb(fromHex: hex)))
        }
        for match in line.matches(of: /red:\s*([01](?:\.\d+)?)\s*,\s*green:\s*([01](?:\.\d+)?)\s*,\s*blue:\s*([01](?:\.\d+)?)/) {
            let values = [match.output.1, match.output.2, match.output.3].compactMap { Double($0) }.map { Int(($0 * 255).rounded()) }
            found.append((values.map { String(format: "%02X", $0) }.joined(), values))
        }
        return found
    }

    /// 跨行的寫法(Swift 的 `red: 0x.., green: 0x.., blue: 0x..`、Asset 的 `"red": "0x.."` 分行,icon.json 的 `srgb:r,g,b,a`)。
    static func multilineColors(in text: String) -> [(offset: Int, hex: String, rgb: [Int])] {
        var found: [(Int, String, [Int])] = []
        func line(of index: String.Index) -> Int { text[..<index].filter { $0 == "\n" }.count + 1 }
        for match in text.matches(of: /"?red"?\s*:\s*"?0x([0-9A-Fa-f]{2})"?\s*,\s*"?green"?\s*:\s*"?0x([0-9A-Fa-f]{2})"?\s*,\s*"?blue"?\s*:\s*"?0x([0-9A-Fa-f]{2})/) {
            let values = [match.output.1, match.output.2, match.output.3].compactMap { Int($0, radix: 16) }
            found.append((line(of: match.range.lowerBound), values.map { String(format: "%02X", $0) }.joined(), values))
        }
        for match in text.matches(of: /srgb:([0-9.]+),([0-9.]+),([0-9.]+),[0-9.]+/) {
            let values = [match.output.1, match.output.2, match.output.3].compactMap { Double($0) }.map { Int(($0 * 255).rounded()) }
            found.append((line(of: match.range.lowerBound), values.map { String(format: "%02X", $0) }.joined(), values))
        }
        return found
    }

    /// 唯一的具名例外:只在指定檔案、同一行有 token 名的流量圖 Wi-Fi 色。
    static func isNamedException(_ hit: Hit, lineText: String) -> Bool {
        hit.hex == wifiExceptionHex && wifiExceptionPaths.contains(hit.path) && lineText.contains(wifiExceptionToken)
    }

    static func hits(in files: [Scanned], applyingException: Bool = true) -> [Hit] {
        var result: [Hit] = []
        for file in files {
            let lines = file.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var candidates: [Hit] = []
            let exceptionRanges: [String: ClosedRange<Int>] = Dictionary(
                uniqueKeysWithValues: typeExceptions.filter { $0.path == file.path }.compactMap { entry in
                    lineRange(ofType: entry.type, in: lines).map { (entry.path, $0) }
                })
            for (index, text) in lines.enumerated() {
                for color in colors(in: text, allowsShortHex: file.path.hasPrefix("docs/site/")) {
                    candidates.append(Hit(path: file.path, line: index + 1, hex: color.hex, rgb: color.rgb))
                }
            }
            for color in multilineColors(in: file.text) { candidates.append(Hit(path: file.path, line: color.offset, hex: color.hex, rgb: color.rgb)) }
            for hit in candidates {
                let text = lines[hit.line - 1]
                if text.contains("colorHex:exempt") { continue }
                if applyingException && isNamedException(hit, lineText: text) { continue }
                if applyingException, let range = exceptionRanges[file.path], range.contains(hit.line) { continue }
                result.append(hit)
            }
        }
        return result
    }

    static func report(_ hits: [Hit]) -> String { hits.map { "\($0.path):\($0.line) #\($0.hex)" }.joined(separator: "\n") }

    @Test("綠色系的色碼只有 #6DB19A 與增加對比的 #175842、#C6E1D8(src、tests、網站、DESIGN.md、app icon;唯一例外是流量圖 Wi-Fi 的具名色)")
    func onlyTheBrandGreen() {
        let files = Self.scope()
        #expect(files.count > 300, "掃描器找不到原始碼")
        #expect(files.contains { $0.path.hasSuffix("AppIconBeta.icon/Assets/1-paw.svg") }, "Beta app icon 要在掃描範圍")
        for required in ["AppIcon.icon/icon.json", "AccentColor.colorset/Contents.json", "DESIGN.md", "tests/PurrdrFeaturesTests/ColorHexGuardTests.swift"] {
            #expect(files.contains { $0.path.hasSuffix(required) }, "\(required) 要在掃描範圍")
        }
        let bad = Self.hits(in: files).filter { Self.isGreenish($0.rgb) && !Self.allowed.contains($0.hex) }
        #expect(bad.isEmpty, "綠色一律是 #6DB19A(app icon 綠):\n\(Self.report(bad))")
    }

    @Test("舊的綠(舊主色與歷代主色)在 src 與 tests 不得出現,任何寫法;唯一例外是流量圖 Wi-Fi 的具名色")
    func retiredGreensAreGone() {
        var violations: [String] = []
        for file in Self.files(under: "src", extensions: ["swift", "json", "html", "js", "svg"]) + Self.files(under: "tests", extensions: ["swift"]) {
            for (index, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let upper = line.uppercased()
                if upper.contains("COLORHEX:EXEMPT") { continue }
                let found = Self.retired.filter { upper.contains($0) }
                let named = Hit(path: file.path, line: index + 1, hex: Self.wifiExceptionHex, rgb: [])
                if found == [Self.wifiExceptionHex], Self.isNamedException(named, lineText: String(line)) { continue }
                if !found.isEmpty { violations.append("\(file.path):\(index + 1)") }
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

    @Test("整型別例外:每個例外的檔案與型別都真的存在,且只涵蓋那個型別的範圍")
    func typeExceptionsExist() throws {
        for entry in Self.typeExceptions {
            let text = try String(contentsOf: Self.root.appending(path: entry.path), encoding: .utf8)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let range = try #require(Self.lineRange(ofType: entry.type, in: lines), "\(entry.path) 找不到型別 \(entry.type)")
            #expect(range.count > 3, "\(entry.type) 範圍")
        }
        // 同一個檔案、型別外的整數綠色仍紅
        let outside = "struct Other {\n    let a = 0x2F5F00\n}"  // colorHex:exempt 掃描器樣本
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrFeatures/CodeSyntaxPalette.swift", text: "enum CodeSyntaxPalette {\n    let a = 0x2F5F00\n}\n" + outside)]).map(\.line) == [5])  // colorHex:exempt 掃描器樣本
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrFeatures/Other.swift", text: "enum CodeSyntaxPalette {\n    let a = 0x2F5F00\n}")]).count == 1, "別的檔案同名型別不放行")  // colorHex:exempt 掃描器樣本
    }

    @Test("整數寫法也抓得到:0xRRGGBB 的綠色不是允許的色碼就紅")
    func integerLiteralsAreScanned() {
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrFeatures/A.swift", text: "let c = 0x2F5F00")]).map(\.hex) == ["2F5F00"])  // colorHex:exempt 掃描器樣本
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrFeatures/A.swift", text: "let c = 0xD70015")]).count == 1, "紅色也會被抓到,但不是綠,不會失敗")
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrFeatures/A.swift", text: "let c = 0xD70015")]).allSatisfy { !Self.isGreenish($0.rgb) })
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
        #expect(Self.colors(in: "#6DB19A").first?.hex == "6DB19A")
        let json = "{ \"red\": \"0x21\",\n \"green\": \"0x7A\",\n \"blue\": \"0x5C\" }"  // colorHex:exempt 掃描器樣本
        #expect(Self.hits(in: [Scanned(path: "src/x.json", text: json)]).map(\.hex) == ["217A5C"], "json 的多行寫法")  // colorHex:exempt 掃描器樣本
        #expect(Self.hits(in: [Scanned(path: "src/i.json", text: "\"solid\": \"srgb:0.12941,0.47843,0.36078,1.00000\"")]).map(\.hex) == ["217A5C"], "icon.json 的 srgb")  // colorHex:exempt 掃描器樣本
    }

    @Test("具名例外只放行指定檔案裡有 token 名的那一行,別處同一個色碼仍紅")
    func namedExceptionIsNarrow() {
        let wifi = "public static let dataUsageWifi = ThemeColor(red: 0x21, green: 0x7A, blue: 0x5C)"  // colorHex:exempt 掃描器樣本
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrCore/BrandColor.swift", text: wifi)]).isEmpty)
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrFeatures/Other.swift", text: wifi)]).count == 1, "別的檔案")
        #expect(Self.hits(in: [Scanned(path: "src/PurrdrCore/BrandColor.swift", text: "let other = ThemeColor(red: 0x21, green: 0x7A, blue: 0x5C)")]).count == 1, "同檔案但不是那個 token")  // colorHex:exempt 掃描器樣本
    }
}
