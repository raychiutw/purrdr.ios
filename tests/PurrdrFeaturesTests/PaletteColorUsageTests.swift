import Foundation
import PurrdrTestSupport
import Testing

/// 顏色的上鎖守門(#1556、#1597):`src/PurrdrDesign` 以外不寫色值、不直接用系統色或舊色彩型別。
/// 單行例外寫 `// palette:exempt <原因>`(同一行或上一行);整檔例外只有 `fileExceptions`,過期會紅。
/// 以 token 比對:註解與字串字面值不算。自己疊不透明度另由 `RemainingColorTests` 守。
@Suite("色票用法守門")
struct PaletteColorUsageTests {
    /// 整檔例外(相對 `src/`):DESIGN「色彩」明定不在色票範圍的顏色資料。
    static let fileExceptions: [String: String] = [
        "PurrdrCore/TerminalColorScheme.swift": "終端機的 ANSI 配色是終端機的資料(色值有出處與授權),不是 app 的介面色",
    ]

    /// `.名稱` 寫法的系統色與階層樣式(隱含成員或 `Color.`／`UIColor.` 開頭;`color.red` 這種屬性不算)。
    static let systemColors: Set<String> = [
        "primary", "secondary", "tertiary", "quaternary", "quinary",
        "red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue", "indigo", "purple", "pink", "brown", "gray",
        "white", "black", "accentColor", "separator",
        "label", "secondaryLabel", "tertiaryLabel", "quaternaryLabel",
        "systemBackground", "secondarySystemBackground", "tertiarySystemBackground",
        "systemGroupedBackground", "secondarySystemGroupedBackground", "tertiarySystemGroupedBackground",
        "systemFill", "secondarySystemFill", "tertiarySystemFill", "quaternarySystemFill",
        "systemRed", "systemOrange", "systemYellow", "systemGreen", "systemBlue", "systemPink", "systemPurple",
        "systemGray", "systemGray2", "systemGray3", "systemGray4", "systemGray5", "systemGray6",
        "systemTeal", "systemMint", "systemIndigo", "systemBrown", "systemCyan", "lightGray", "darkGray", "magenta",
        "placeholderText", "opaqueSeparator", "darkText", "lightText",
    ]

    /// 名稱太常見、只在明寫顏色型別時算(`Color(.link)`、`UIColor.link`;`[.link: url]` 是屬性字串的 key)。
    static let typedOnlyColors: Set<String> = ["link"]

    /// 舊色彩型別與它們的 ShapeStyle 寫法(任何出現處)。
    static let oldTypes: Set<String> = [
        "AccessibleColors", "brandSolid", "softAccentFill", "prominentFill", "onProminentFill", "userBubbleFill",
        "secondaryText", "destructiveText", "destructiveButtonText", "destructiveButtonFill", "onDestructiveButtonFill",
        "statusNeedsYouText", "statusWorkingText", "neutralSelection", "appAccent", "commandText", "BrandColor",
        "DisabledProminentFill", "LightColorPair", "AppSurface", "dataUsageCellularColor", "photoMarkOpacity",
    ]

    /// 以這些開頭加 `(` 就是在寫色碼。
    static let colorTypes: Set<String> = ["Color", "UIColor", "ThemeColor", "NSColor", "CGColor", "CIColor"]
    static let componentLabels: Set<String> = [
        "red", "white", "hex", "hue", "gray", "srgbRed", "displayP3Red", "calibratedRed", "calibratedWhite", "deviceRed", "deviceWhite",
        "genericGrayGamma2_2Gray", "genericCMYKCyan", "colorSpace", "color", "string", "cgColor", "named",
    ]
    /// CoreGraphics 直接填分量的呼叫;傳現成顏色(`setFillColor(color.cgColor)`)不算。
    static let componentSetters: Set<String> = ["setFillColor", "setStrokeColor"]
    static let setterLabels: Set<String> = ["red", "gray", "cyan"]

    static func violations(in file: SourceFile) -> [String] {
        let tokens = file.tokens
        func text(_ index: Int) -> String { tokens.indices.contains(index) ? tokens[index].text : "" }
        func isComponents(_ index: Int) -> Bool {
            componentLabels.contains(text(index)) || text(index) == "." && text(index + 1) == "sRGB"
        }
        var found: [String] = []
        for index in tokens.indices where tokens[index].kind == .identifier {
            let name = tokens[index].text
            var hit: String?
            if oldTypes.contains(name) || ["colorLiteral", "withAlphaComponent", "withAlpha"].contains(name) {
                hit = name
            } else if colorTypes.contains(name), text(index + 1) == "(",
                      isComponents(index + 2) || tokens.indices.contains(index + 2) && tokens[index + 2].kind == .string {
                hit = "\(name)(\(text(index + 2))"
            } else if componentSetters.contains(name), text(index + 1) == "(", setterLabels.contains(text(index + 2)),
                      text(index + 3) == ":" {
                hit = "\(name)(\(text(index + 2))"
            } else if colorTypes.contains(name), text(index + 1) == ".", text(index + 2) == "init", text(index + 3) == "(",
                      isComponents(index + 4) {
                hit = "\(name).init(\(text(index + 4))"
            } else if name == "init", text(index - 1) == ".", ["=", "(", ",", ":", "[", "return"].contains(text(index - 2)),
                      text(index + 1) == "(", ["red", "white", "hue", "gray", "srgbRed", "calibratedRed", "calibratedWhite", "deviceRed"].contains(text(index + 2)) {
                hit = ".init(\(text(index + 2))"
            } else if typedOnlyColors.contains(name), text(index - 1) == ".", colorTypes.contains(text(index - 2))
                        || text(index - 2) == "(" && colorTypes.contains(text(index - 3)) {
                hit = ".\(name)"
            } else if text(index - 1) == ".", systemColors.contains(name) || name == "onAccent", isColorReference(tokens, dot: index - 1) {
                hit = ".\(name)"
            }
            guard let hit else { continue }
            let line = tokens[index].line
            if !isExempt(file, line: line) { found.append("\(file.name):\(line) \(hit)") }
        }
        return found
    }

    /// `.x` 是不是在指顏色:`Color.x`、`UIColor.x`、`ShapeStyle.x` 或隱含成員 `.x`。
    /// `palette(.onAccent)` 是色票 token;`role: .destructive`、`color.red`(屬性)不算。
    static func isColorReference(_ tokens: [SourceToken], dot: Int) -> Bool {
        guard dot > 0 else { return true }
        let previous = tokens[dot - 1]
        if previous.text == "(", dot >= 2, tokens[dot - 2].text == "palette" { return false }
        // `$0.label` 是屬性;`a?.label` 是 optional chaining(`label` 不會出現在三元運算的分支)。
        if previous.kind == .number || previous.text == "?" && tokens[dot + 1].text == "label" { return false }
        switch previous.kind {
        case .identifier:
            // 修飾鏈與型別後面的成員:只有顏色型別、`.fill`／`.background` 樣式與控制流關鍵字後面的隱含成員算。
            return ["Color", "UIColor", "NSColor", "CGColor", "ShapeStyle", "HierarchicalShapeStyle", "fill", "background", "return", "else", "in"].contains(previous.text)
        case .punctuation:
            return previous.text != ")" && previous.text != "]"
        default:
            return true
        }
    }

    static func isExempt(_ file: SourceFile, line: Int) -> Bool {
        file.comments.contains { comment in
            guard comment.line == line || comment.line == line - 1,
                  let marker = comment.text.range(of: "palette:exempt") else { return false }
            return !comment.text[marker.upperBound...].trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// `src/` 裡 `PurrdrDesign` 以外、有可能寫到顏色的 Swift 檔(名稱是相對 `src/` 的路徑)。
    /// 顏色型別要 import 介面框架或寫出 `Color` 才用得到,其餘檔案不必切 token。
    static let screenFiles: [SourceFile] = {
        let root = ColorHexGuardTests.root.appending(path: "src").standardizedFileURL.path + "/"
        let sources = (try? SourceTree.swiftSources(under: ColorHexGuardTests.root.appending(path: "src"))) ?? []
        return sources.compactMap { source -> (String, SourceTree.Source)? in
            let path = String(source.url.standardizedFileURL.path.dropFirst(root.count))
            guard !path.hasPrefix("PurrdrDesign/"),
                  ["Color", "SwiftUI", "UIKit", "AppKit", "WidgetKit"].contains(where: source.contains) else { return nil }
            return (path, source)
        }.sorted { $0.0 < $1.0 }.map { SourceFile(name: $0.0, text: $0.1.text) }
    }()

    @Test("色票模組以外不直接用色(整個 src,含小工具與核心)")
    func codeOutsideDesignUsesPalette() {
        #expect(Self.screenFiles.count > 100, "找不到 src 的原始碼")
        #expect(Self.screenFiles.contains { $0.name.hasPrefix("App/PurrdrWidgets/") }, "掃不到小工具")
        let found = Self.screenFiles.filter { Self.fileExceptions[$0.name] == nil }.flatMap(Self.violations(in:))
        #expect(found.isEmpty, "改用 .palette(.…),例外寫 // palette:exempt <原因>:\n\(found.joined(separator: "\n"))")
    }

    @Test("整檔例外不過期:檔案存在而且還有直接用色")
    func fileExceptionsAreCurrent() {
        for path in Self.fileExceptions.keys {
            let used = Self.screenFiles.first { $0.name == path }.map { !Self.violations(in: $0).isEmpty } ?? false
            #expect(used, "\(path) 不需要例外了,從清單拿掉")
        }
    }

    @Test("單行例外不過期:寫了 palette:exempt 的地方真的有直接用色")
    func lineExemptionsAreCurrent() {
        for file in Self.screenFiles where file.comments.contains(where: { $0.text.containsBytes("palette:exempt") }) {
            var stripped = file
            stripped.comments = []
            let lines = Set(Self.violations(in: stripped).compactMap { Int($0.split(separator: ":").last?.split(separator: " ").first ?? "") })
            for comment in file.comments where comment.text.contains("palette:exempt") {
                #expect(lines.contains(comment.line) || lines.contains(comment.line + 1), "\(file.name):\(comment.line) 的例外用不到了")
            }
        }
    }

    @Test("掃描:各種直接用色的寫法", arguments: [
        ".foregroundStyle(.secondary)", ".foregroundStyle(Color.primary)", "let c = Color.white.opacity(0.3)",
        "x.tint(flag ? .red : .orange)", ".background(.fill.tertiary)", ".fill(.tertiary)", "return .black",
        "let u = UIColor.label", "UIColor(red: 0, green: 0, blue: 0, alpha: 1)", "Color(white: 0.5)",
        "Color(.sRGB, red: 1, green: 1, blue: 1)", "ThemeColor(red: 0x10, green: 0x10, blue: 0x10)",
        ".foregroundStyle(.secondaryText)", "AccessibleColors.accent.color", ".background(AppSurface.page)",
        ".fill(.brandSolid)", ".foregroundStyle(.onAccent)", "Color(.systemGray5)",
        ".foregroundStyle(.teal)", "Color(.systemTeal)", "UIColor.systemMint", "x.textColor = .systemIndigo", "Color(.systemCyan)",
        "Color(.systemBrown)", "UIColor.lightGray", "x.backgroundColor = .lightGray", "Color(uiColor: .darkGray)", "Color(.link)", "UIColor.link",
        "Color(.placeholderText)", "Color(.opaqueSeparator)", "UIColor.magenta", "Color.init(red: 1, green: 0, blue: 0)",
        "UIColor.init(white: 0, alpha: 1)", "let c: Color = .init(red: 1, green: 0, blue: 0)",
        "HierarchicalShapeStyle.secondary", "ShapeStyle.tertiary",
        #"Color("Accent")"#, "UIColor(named: name)", "Color(hex: value)", "CGColor(red: 0, green: 0, blue: 0, alpha: 1)",
        "let c = #colorLiteral(red: 1, green: 0, blue: 0, alpha: 1)", "color.withAlphaComponent(0.5)", "context.setFillColor(CGColor.white)", "NSColor.black",
        "CIColor(red: 1, green: 0, blue: 0)", "CIColor(color: x)", #"CIColor(string: "1 0 0 1")"#, "CGColor(gray: 0.5, alpha: 1)",
        "CGColor(genericGrayGamma2_2Gray: 0.5, alpha: 1)", "CGColor(colorSpace: space, components: c)",
        "NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1)", "NSColor(calibratedWhite: 0.5, alpha: 1)",
        "NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)", "UIColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)",
        "context.setFillColor(gray: 1, alpha: 1)", "context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)",
        "context.setStrokeColor(gray: 0, alpha: 1)", "context.setStrokeColor(red: 1, green: 0, blue: 0, alpha: 1)",
    ])
    func detects(code: String) {
        #expect(!Self.violations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "抓不到:\(code)")
    }

    @Test("掃描:色票寫法、非顏色用法、註解、字串與有原因的例外不算", arguments: [
        ".foregroundStyle(.palette(.onAccent))", ".foregroundStyle(.palette(.separator))", "Double(color.red)",
        "Button(role: .destructive) {}", "items.map { $0.label }", "workspace?.label", ".frame(maxWidth: AppLayout.pageContentWidth)", "// .secondary",
        #"let s = "Color.white .secondary""#, "x.foregroundStyle(.white) // palette:exempt 相機取景框",
        "// palette:exempt 相機取景框\nx.foregroundStyle(.white)", ".foregroundStyle(.tint)",
        "result.addAttributes([.link: url], range: range)", "case .link(let url): break", "run.link = URL(string: path)",
        "element.accessibilityTraits = .link", "if let link = instruction.link {}", "super.tintColor = newValue",
        "self.init(red: 1, green: 1, blue: 1)", "let p = Point.init(x: 1, y: 2)",
        "context.setFillColor(color.cgColor)", "context.setStrokeColor(PaletteColor.ink.uiColor.cgColor)",
    ])
    func ignores(code: String) {
        #expect(Self.violations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "不該算:\(code)")
    }

    /// 綠色填色的寫法(`.tint(…)`、`.fill(…)`、`.background(…)` 或按鈕樣式的填色)。
    static let greenFills = ["palette(.accent)"]
    static let onGreen: Set<String> = [".palette(.onAccent)"]

    /// 綠底旁的前景:離填色最近的 `foregroundStyle(…)` 要是 `on-accent`。
    static func greenFillViolations(in file: SourceFile) -> [String] {
        let tokens = file.tokens.map(\.text)
        func argument(after index: Int) -> String {
            var depth = 0, result = ""
            for text in tokens[(index + 1)...] {
                if text == "(" { depth += 1; if depth == 1 { continue } }
                if text == ")" { depth -= 1; if depth == 0 { break } }
                result += text
            }
            return result
        }
        let calls = tokens.indices.filter { tokens.indices.contains($0 + 1) && tokens[$0 + 1] == "(" }
        let foregrounds = calls.filter { tokens[$0] == "foregroundStyle" }
        var found: [String] = []
        for index in calls where ["tint", "fill", "background"].contains(tokens[index]) {
            let value = argument(after: index)
            let line = file.tokens[index].line
            guard greenFills.contains(where: value.contains) else { continue }
            let nearest = foregrounds.min { abs($0 - index) < abs($1 - index) }
            if nearest.map({ onGreen.contains(argument(after: $0)) }) != true {
                found.append("\(file.name):\(line) 綠底旁的前景不是 on-accent")
            }
        }
        return found
    }

    @Test("綠底填色一律配 on-accent")
    func greenFillsPairWithOnAccent() {
        let files = SourceScan.files(.features)
        let found = files.flatMap(Self.greenFillViolations(in:))
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        let fills = files.reduce(0) { $0 + $1.count("palette(.accent)") }
        #expect(fills >= 5, "掃描器找不到綠底(掃描規則壞了?)")
    }

    @Test("綠底守門:抓得到別的前景", arguments: [
        "x.foregroundStyle(.white).background(.palette(.accent), in: .circle)",
        "x.buttonStyle(.borderedProminent).tint(.palette(.accent))",
        "x.tint(.palette(.accent)).foregroundStyle(.palette(.ink))",
    ])
    func detectsBadGreenFill(code: String) {
        #expect(!Self.greenFillViolations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "抓不到:\(code)")
    }

    @Test("綠底守門:成對的寫法與非填色不算", arguments: [
        "x.foregroundStyle(.palette(.onAccent)).background(.palette(.accent), in: .circle)",
        "x.tint(.palette(.accent)).foregroundStyle(.palette(.onAccent))",
        "x.tint(AccentTintStyle())",
    ])
    func allowsPairedGreenFill(code: String) {
        #expect(Self.greenFillViolations(in: SourceFile(name: "S.swift", text: code)).isEmpty, "不該算:\(code)")
    }

    @Test("例外沒寫原因不算例外")
    func exemptNeedsReason() {
        #expect(!Self.violations(in: SourceFile(name: "S.swift", text: "x.foregroundStyle(.white) // palette:exempt")).isEmpty)
    }
}
