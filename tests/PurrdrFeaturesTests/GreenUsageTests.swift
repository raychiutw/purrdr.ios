import Foundation
import Testing

/// 色碼字面值的 token 掃描(綠色與系統底色守門共用)。只看程式碼 token:註解不算,字串只在 `#RRGGBB` 形式時才讀內文。
struct ColorLiteral {
    var match: SourceMatch
    /// 0...255 的 R、G、B。
    var rgb: [Int]
}

extension SourceSlice {
    private func isHexByte(_ token: SourceToken) -> Bool {
        token.kind == .number && token.text.count == 4 && token.text.lowercased().hasPrefix("0x")
            && token.text.dropFirst(2).allSatisfy(\.isHexDigit)
    }

    /// `0xHH, 0xHH, 0xHH`(每一段前可帶 `red:`／`green:`／`blue:` 標籤)。
    func hexByteLiterals() -> [ColorLiteral] {
        var result: [ColorLiteral] = []
        var seen = Set<Int>()
        for start in tokens.indices {
            var cursor = start
            var values: [Int] = []
            var firstNumber = start
            for position in 0 ..< 3 {
                if cursor + 1 < tokens.count, tokens[cursor].kind == .identifier, tokens[cursor + 1].text == ":" { cursor += 2 }
                guard cursor < tokens.count, isHexByte(tokens[cursor]), let value = Int(tokens[cursor].text.dropFirst(2), radix: 16) else { break }
                if position == 0 { firstNumber = cursor }
                values.append(value)
                cursor += 1
                if position < 2 {
                    guard cursor < tokens.count, tokens[cursor].text == "," else { break }
                    cursor += 1
                }
            }
            if values.count == 3, seen.insert(firstNumber).inserted {
                result.append(ColorLiteral(match: SourceMatch(file: file, line: tokens[firstNumber].line, range: firstNumber ..< cursor), rgb: values))
            }
        }
        return result
    }

    /// 字串裡的 `#RRGGBB`。
    func hexStringLiterals() -> [ColorLiteral] {
        let expression = #/#([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})\b/#
        return tokens.indices.compactMap { index in
            guard tokens[index].kind == .string, let found = tokens[index].text.firstMatch(of: expression) else { return nil }
            let rgb = [found.output.1, found.output.2, found.output.3].compactMap { Int($0, radix: 16) }
            return ColorLiteral(match: SourceMatch(file: file, line: tokens[index].line, range: index ..< index + 1), rgb: rgb)
        }
    }

    /// `Color(red: 0.1, green: 0.2, blue: 0.3)`／`UIColor(...)`(可帶 `.sRGB,`),只收 0...1 的值並換成 0...255。
    func decimalColorLiterals() -> [ColorLiteral] {
        var result: [ColorLiteral] = []
        for start in tokens.indices where tokens[start].kind == .identifier && tokens[start].text.hasSuffix("Color") {
            var cursor = start + 1
            guard cursor < tokens.count, tokens[cursor].text == "(" else { continue }
            cursor += 1
            if cursor + 2 < tokens.count, tokens[cursor].text == ".", tokens[cursor + 1].text == "sRGB", tokens[cursor + 2].text == "," { cursor += 3 }
            var values: [Double] = []
            for (position, label) in ["red", "green", "blue"].enumerated() {
                guard cursor + 2 < tokens.count, tokens[cursor].text == label, tokens[cursor + 1].text == ":",
                      tokens[cursor + 2].kind == .number, let value = Double(tokens[cursor + 2].text) else { break }
                values.append(value)
                cursor += 3
                if position < 2 {
                    guard cursor < tokens.count, tokens[cursor].text == "," else { break }
                    cursor += 1
                }
            }
            // 值大於 1 的是 0～255 寫法(例如 `120 / 255` 的分子被抓到),略過;只看 0～1。
            guard values.count == 3, values.allSatisfy({ $0 <= 1 }) else { continue }
            result.append(ColorLiteral(match: SourceMatch(file: file, line: tokens[start].line, range: start ..< cursor),
                                       rgb: values.map { Int(($0 * 255).rounded()) }))
        }
        return result
    }
}

/// 綠色統一為主色(#649,ADR-0011):app 自己畫的綠只有主色(翡翠綠)。
/// 終端機 ANSI、主機主題的綠是語意色,不在掃描範圍(它們在 PurrdrCore 的 XtermPalette／HostTheme 與 PaneTerminalView、HostThemeViews)。
@Suite("綠色只用主色")
struct GreenUsageTests {
    /// 不屬於 app 自繪色的檔案:終端機與主機主題。
    private static let exempt: Set<String> = ["PaneTerminalView.swift", "HostThemeViews.swift"]

    private static func scanned() throws -> [SourceFile] {
        let features = SourceScan.files(.features)
        #expect(features.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        return features.filter { !exempt.contains($0.name) } + [try SourceScan.file("AgentProfile.swift", in: .core)]
    }

    /// 綠色為主:g 比 r 高 20 以上、比 b 高 8 以上。
    static func isGreenish(_ rgb: [Int]) -> Bool {
        rgb.count == 3 && rgb[1] > rgb[0] + 20 && rgb[1] > rgb[2] + 8
    }

    /// 前面不是識別字或 `.` 的隱含成員寫法(`.green`、三元式 `? .green : .red`、型別標註 `: Color = .green`)。
    static func implicitMembers(_ names: [String], in file: SourceFile) -> [SourceMatch] {
        file.all.matches { tokens, index in
            guard tokens[index].text == ".", index + 1 < tokens.count, names.contains(tokens[index + 1].text) else { return false }
            guard index > 0 else { return true }
            return !([.identifier, .number].contains(tokens[index - 1].kind) || tokens[index - 1].text == ".")
        }
    }

    @Test("沒有系統綠、薄荷、青綠(.green／.mint／.teal、systemGreen…;含三元式與型別標註的隱含成員寫法)")
    func noSystemGreens() throws {
        let found = try Self.scanned().flatMap { file in
            Self.implicitMembers(["green", "mint", "teal"], in: file)
                + ["green", "mint", "teal"].flatMap { file.matches("*Color.\($0)") }
                + ["systemGreen", "systemMint", "systemTeal"].flatMap { file.matches(".\($0)") }
        }
        #expect(found.isEmpty, "綠色一律用主色(Color.appAccent):\n\(SourceScan.report(found))")
    }

    @Test("掃描:隱含成員與限定寫法的綠色都抓得到,主色與其他物件的 .green 屬性不算")
    func greenDetectionScansCommonForms() {
        func hits(_ text: String) -> Int {
            let file = SourceFile(name: "S.swift", text: text)
            return Self.implicitMembers(["green", "mint", "teal"], in: file).count
                + file.matches("*Color.green").count + file.matches(".systemGreen").count
        }
        #expect(hits("let a: Color = .green") == 1)
        #expect(hits("let b = ok ? .green : .red") == 1)
        #expect(hits("let c = Color.green") == 1)
        #expect(hits("let d = UIColor.systemGreen") == 1)
        #expect(hits("let e = theme.green\nlet f = Color.appAccent\n// .green\nlet g = \".green\"") == 0)
    }

    /// 綠色為主的色碼只能是主色,或流量圖 Wi-Fi 的「主色同色相另一階」(#649)。
    @Test("沒有非主色的綠色色碼")
    func noOtherGreenHex() throws {
        let accent: Set<[Int]> = [[0x0B, 0x7A, 0x5C], [0x3C, 0xCF, 0x9E], [0x07, 0x5C, 0x45], [0x5D, 0xE0, 0xB3],
            [0x2E, 0x9C, 0x7A], [0x22, 0x9C, 0x77], [0x1F, 0x8A, 0x6B], [0x28, 0xA6, 0x7F],  // Wi-Fi 階(DataUsageColorsTests 驗對比)
            [0x7F, 0xE3, 0xC1],  // 文字按鈕深色增加對比(#862 使用者定案,InlineButtonStyleTests 驗對比)
            [0x05, 0x45, 0x34], [0x8A, 0xF0, 0xCC],  // 聊天列「工作中」狀態字的增加對比版(主色同色相深/亮一階,ChatRowRedesignTests 驗 ≥ 7:1)
        ]
        let found = try Self.scanned().flatMap { file in
            (file.all.hexByteLiterals() + file.all.hexStringLiterals()).filter { !accent.contains($0.rgb) && Self.isGreenish($0.rgb) }.map(\.match)
        }
        #expect(found.isEmpty, "非主色的綠:\n\(SourceScan.report(found))")
    }

    /// 十進位寫法 `Color(red: 0.2, green: 0.8, blue: 0.3)`(0～1)換成 0～255 後套同一個「綠色為主」的條件。
    @Test("沒有十進位的綠色色值(Color／UIColor 的 red:green:blue:)")
    func noDecimalGreens() throws {
        let found = try Self.scanned().flatMap { $0.all.decimalColorLiterals().filter { Self.isGreenish($0.rgb) }.map(\.match) }
        #expect(found.isEmpty, "非主色的綠:\n\(SourceScan.report(found))")
    }

    @Test("掃描:三種色碼寫法都讀得出數值,多行與標籤不影響")
    func colorLiteralScanning() {
        let file = SourceFile(name: "S.swift", text: """
        let a = Color(red: 0x10 / 255, green: 0.8, blue: 0.3)
        let b = Color(.sRGB, red: 0.1, green: 0.8, blue: 0.2)
        let c = ThemeColor(0x10, 0xC0, 0x20)
        let d = X(red: 0x10, green: 0xC0, blue: 0x20)
        let e = Color(
            red: 0.1,
            green: 0.8,
            blue: 0.2)
        let f = "#10C020"
        """)
        let decimals = file.all.decimalColorLiterals()
        #expect(decimals.map(\.match.line) == [2, 5])
        #expect(decimals.allSatisfy { Self.isGreenish($0.rgb) })
        let bytes = file.all.hexByteLiterals()
        #expect(bytes.map(\.rgb) == [[0x10, 0xC0, 0x20], [0x10, 0xC0, 0x20]])
        #expect(file.all.hexStringLiterals().map(\.rgb) == [[0x10, 0xC0, 0x20]])
    }
}
