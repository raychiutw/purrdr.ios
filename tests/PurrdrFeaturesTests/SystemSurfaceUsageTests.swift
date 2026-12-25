import Foundation
import Testing

/// 底色與文字回到系統色(#646,取代 #379):原始碼不寫死底色色碼、不留 app 自訂的深色層次與 tab 選取色。
@Suite("系統底色用法")
struct SystemSurfaceUsageTests {
    /// 系統背景的 RGB 值(對比測試的背景,不是 app 自己指定的底色)。
    private static let surfaceHexes = ["1C1C1E", "2C2C2E", "3A3A3C", "242426", "363638", "444446"]

    private static func features() -> [SourceFile] {
        let files = SourceScan.files(.features)
        #expect(files.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        return files
    }

    private static func bytes(_ hex: String) -> [Int] {
        stride(from: 0, to: 6, by: 2).compactMap { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return Int(hex[start ..< hex.index(start, offsetBy: 2)], radix: 16)
        }
    }

    /// 寫死的系統底色:`0x1C1C1E`、字串 `"#1C1C1E"`、三段 `0x1C, 0x1C, 0x1E`、`AppSurface.dark…`。
    static func hardCodedSurfaces(in file: SourceFile) -> [SourceMatch] {
        let surfaces = Set(surfaceHexes.map(bytes))
        let single = file.all.matches { tokens, index in
            tokens[index].kind == .number && surfaceHexes.contains { "0x\($0)".caseInsensitiveCompare(tokens[index].text) == .orderedSame }
        }
        let strings = file.all.hexStringLiterals().filter { surfaces.contains($0.rgb) }.map(\.match)
        let triples = file.all.hexByteLiterals().filter { surfaces.contains($0.rgb) }.map(\.match)
        return single + strings + triples + file.matches("AppSurface.dark*")
    }

    @Test("沒有寫死的底色色碼:系統背景值(#1C1C1E 等)與 AppSurface.dark* 都不在程式碼裡(0x 寫法、字串 #RRGGBB、三段 red/green/blue)")
    func noHardCodedSurfaceHex() {
        // 色票單一來源(#1557)要記下這些值做對比測試與非系統色 token;畫面仍不得寫。
        let found = Self.features().filter { $0.name != "Palette.swift" }.flatMap(Self.hardCodedSurfaces(in:))
        #expect(found.isEmpty, "底色用系統語意色:\n\(SourceScan.report(found))")
    }

    @Test("掃描:各種寫死底色的寫法都抓得到,註解與無關色碼不算")
    func surfaceDetectionScansCommonForms() {
        func hits(_ text: String) -> Int { Self.hardCodedSurfaces(in: SourceFile(name: "S.swift", text: text)).count }
        #expect(hits("let a = Color(hex: 0x1C1C1E)") == 1)
        #expect(hits("let b = \"#2c2c2e\"") == 1)
        #expect(hits("let c = Color(red: 0x1C, green: 0x1C, blue: 0x1E)") == 1)
        #expect(hits("let d = AppSurface.darkRow") == 1)
        #expect(hits("// 0x1C1C1E\nlet e = Color(hex: 0x123456)\nlet f = \"#FFFFFF\"") == 0)
    }

    /// `.background`／`.listRowBackground`／`.containerBackground`／`.fill` 後面的括號或大括號內容(跨行、巢狀都算)。
    static func modifierBodies(in file: SourceFile) -> [SourceSlice] {
        [".background", ".listRowBackground", ".containerBackground", ".fill"].flatMap { name in
            file.matches(name).compactMap { match -> SourceSlice? in
                let open = match.range.upperBound
                guard open < file.tokens.count, ["(", "{"].contains(file.tokens[open].text),
                      let close = SourceScanner.closer(of: open, in: file.tokens) else { return nil }
                return SourceSlice(file: file.name, tokens: Array(file.tokens[open ... close]))
            }
        }
    }

    /// 自訂色寫法:`Color(red…`、`Color(.sRGB, red…`、`Color(hex`、`UIColor(red`、`ThemeColor(`、`0xRRGGBB`、`"#RRGGBB"`。
    static func containsLiteralColor(_ body: SourceSlice) -> Bool {
        let constructors = ["*Color(red", "*Color(.sRGB, red", "*Color(hex", "ThemeColor("]
        if constructors.contains(where: body.contains) { return true }
        let sixDigitHex = body.tokens.contains { $0.kind == .number && $0.text.count == 8 && $0.text.lowercased().hasPrefix("0x") && $0.text.dropFirst(2).allSatisfy(\.isHexDigit) }
        return sixDigitHex || !body.hexStringLiterals().isEmpty
    }

    @Test("畫面的 .background／.listRowBackground／.fill 不用 RGB／十六進位自訂色(含跨行寫法)")
    func backgroundsDoNotUseLiteralColors() {
        let found = Self.features().filter { $0.name != "PaneTerminalView.swift" }.flatMap { file in
            Self.modifierBodies(in: file).filter(Self.containsLiteralColor).map { body in
                SourceMatch(file: file.name, line: body.tokens.first?.line ?? 0, range: 0 ..< 0)
            }
        }
        #expect(found.isEmpty, "底色用 AppSurface 或系統語意色:\n\(SourceScan.report(found))")
    }

    @Test("偵測器本身:跨行的 .background 與 .fill 抓得到自訂色")
    func modifierScannerFindsMultilineLiterals() throws {
        let file = SourceFile(name: "S.swift", text: """
        view
            .background {
                Color(red: 0.1, green: 0.2, blue: 0.3)
            }
            .background(Color.accentColor)
            .fill(Color(hex: 0x123456))
            .listRowBackground(Color(.sRGB, red: 0.1, green: 0.2, blue: 0.3))
            .background(Color("#FFFFFF"))
        """)
        let bodies = Self.modifierBodies(in: file)
        #expect(bodies.count == 5)
        #expect(bodies.filter(Self.containsLiteralColor).count == 4)
        #expect(try !Self.containsLiteralColor(bodies.element(at: 1)))
    }

    @Test("AppSurface 沒有自己的深色分支,tab 選取沒有自訂色")
    func noCustomDarkBranchOrTabSelection() throws {
        let surface = try SourceScan.file("AppContainers.swift")
        #expect(!surface.contains("*userInterfaceStyle*"), "AppSurface 直接對應系統語意色,不依深淺色分支")
        let tab = SourceScan.find(["*tabSelection*"], in: Self.features())
        #expect(tab.isEmpty, "tab 選取態交給系統以主色畫:\n\(SourceScan.report(tab))")
    }
}
