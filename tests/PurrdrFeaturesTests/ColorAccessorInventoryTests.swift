import Testing

/// 取色入口窮舉(#1596、#1610):能碰到表格色值的只有 `PurrdrDesign` 與轉接檔(`DesignBoundaryTests`),
/// 這些檔案裡每一個回傳 `Color`／`UIColor` 的宣告都要登記它在 `TokenOverrideTests`(iOS)由哪一段涵蓋;
/// 新增入口沒登記就紅,登記的涵蓋寫法不在測試裡也紅。
@Suite("取色入口窮舉")
struct ColorAccessorInventoryTests {
    static let adapters: Set<String> = ["Palette.swift", "Palette+Syntax.swift", "AccessibleColors.swift", "DataUsageCellularColor.swift"]

    /// 「檔名.名稱(參數標籤)」→(屬性沒有括號;同名 overload 各自登記) `TokenOverrideTests` 裡涵蓋它的寫法。
    static let covered: [String: String] = [
        "SurfaceViews.swift.color": "token.color", "SurfaceViews.swift.uiColor": "token.uiColor",
        "SurfaceViews.swift.surfaceMark(_:)": "Color.surfaceMark(mark)", "SurfaceViews.swift.app(_:)": "UIColor.app(mark)",
        "SurfaceViews.swift.appInlineCode(inBubble:)": "UIColor.appInlineCode(", "SurfaceViews.swift.appBubble(user:)": "UIColor.appBubble(",
        "ListRow.swift.pressedRow(over:)": "UIColor.pressedRow(over:",
        // 解析入口本身:下面每一個入口都經它。
        "Resolution.swift.color": "token.color", "Resolution.swift.uiColor": "token.uiColor",
        "Palette.swift.color": "token.color", "Palette.swift.uiColor": "token.uiColor",
        "Palette.swift.textColor": "token.color", "Palette.swift.palette(_:)": "token.color",
        "Palette+Syntax.swift.color(for:)": "CodeSyntaxPalette.color(for:",
        "AccessibleColors.swift.color": "AccessibleColors.dataUsageWifi.color", "AccessibleColors.swift.uiColor": "AccessibleColors.accent.uiColor",
        "AccessibleColors.swift.destructiveText": "Color.destructiveText", "AccessibleColors.swift.secondaryText": "Color.secondaryText",
        "AccessibleColors.swift.onAccent": "token.color", 
        "AccessibleColors.swift.prominentFill": "token.color", "AccessibleColors.swift.onProminentFill": "token.color",
        "AccessibleColors.swift.resolve(in:)": "token.color", "AccessibleColors.swift.usageTrack": "AccessibleColors.usageTrack",
        "DataUsageCellularColor.swift.dataUsageCellular": "Color.dataUsageCellular",
        "SurfaceViews.swift.resolve(in:)": "token.color",
    ]

    /// `var 名稱: Color`、`var 名稱: UIColor`、`func 名稱(…) -> Color`。
    static func accessors(in file: SourceFile) -> Set<String> {
        let tokens = file.tokens
        var found: Set<String> = []
        for index in tokens.indices where index + 1 < tokens.count {
            if tokens[index].text == "var", index + 3 < tokens.count, tokens[index + 2].text == ":",
               ["Color", "UIColor"].contains(tokens[index + 3].text) {
                found.insert(tokens[index + 1].text)
            }
            if tokens[index].text == "func" {
                var cursor = index + 1
                while cursor < tokens.count, tokens[cursor].text != "(" { cursor += 1 }
                guard let close = SourceScanner.closer(of: cursor, in: tokens) else { continue }
                let after = tokens[(close + 1)...].prefix(3).map(\.text).joined()
                if ["->Color", "->UIColor"].contains(where: after.hasPrefix) {
                    found.insert("\(tokens[index + 1].text)(\(labels(in: Array(tokens[(cursor + 1) ..< close]))))")
                }
            }
        }
        return found
    }

    /// 參數清單的外部標籤,寫法同 Swift 的函式名(`_:in:`):每個最外層逗號分段的第一個詞。
    private static func labels(in parameters: [SourceToken]) -> String {
        var depth = 0
        var atStart = true
        var result = ""
        for token in parameters {
            if ["(", "[", "<"].contains(token.text) { depth += 1 }
            if [")", "]", ">"].contains(token.text) { depth -= 1 }
            if depth == 0, token.text == "," { atStart = true; continue }
            if atStart { result += token.text + ":"; atStart = false }
        }
        return result
    }

    @Test("每個取色入口都登記且有涵蓋")
    func everyAccessorIsCovered() throws {
        let files = SourceScan.files(.design) + SourceScan.files(.features).filter { Self.adapters.contains($0.name) }
        let found = Set(files.flatMap { file in Self.accessors(in: file).map { "\(file.name).\($0)" } })
        let registered = Set(Self.covered.keys)
        #expect(found.subtracting(registered).isEmpty, "新的取色入口,請在 TokenOverrideTests 涵蓋後登記:\(found.subtracting(registered).sorted())")
        #expect(registered.subtracting(found).isEmpty, "已經沒有的入口:\(registered.subtracting(found).sorted())")
        let tests = try String(contentsOf: SourceScan.Target.featuresTests.folder
            .deletingLastPathComponent().appending(path: "PurrdrIOSTests/Tests/TokenOverrideTests.swift"), encoding: .utf8)
        let missing = Set(Self.covered.values).filter { !tests.contains($0) }
        #expect(missing.isEmpty, "TokenOverrideTests 沒有這些寫法:\(missing.sorted())")
    }

    @Test("掃描器認得屬性與函式兩種入口")
    func scanner() {
        let file = SourceFile(name: "S.swift", text: "var a: Color { x }\n var b: UIColor = y\n func c(_ n: Int) -> Color { x }\n var d: Int")
        #expect(Self.accessors(in: file) == ["a", "b", "c(_:)"])
    }

    @Test("同名的另一個參數標籤是另一個入口")
    func overloads() {
        let file = SourceFile(name: "S.swift", text: "func app(_ m: Mark) -> UIColor { x }\n func app(bubble user: Bool, in c: [Int: Int]) -> UIColor { y }")
        #expect(Self.accessors(in: file) == ["app(_:)", "app(bubble:in:)"])
    }
}
