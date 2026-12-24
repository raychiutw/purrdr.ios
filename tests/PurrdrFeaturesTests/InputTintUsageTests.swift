import Foundation
import Testing
@testable import PurrdrDesign

/// 輸入元件的 tint 一律是選取色 `selectionTint`(App 主色綠,#1366,取代 #647 的系統文字色):
/// 游標、選取反白與把手、輸入法提示膠囊都跟著 tint,深色模式用對比足夠的綠。
@Suite("輸入元件 tint 用法")
struct InputTintUsageTests {
    private static func sources() -> [SourceFile] {
        let files = SourceScan.files(.features)
        #expect(files.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        return files
    }

    private static let uikitInputTypes: Set<String> = ["UITextView", "UITextField", "UISearchTextField", "UITextInput", "UIKeyInput"]

    /// 檔案裡頂層宣告、繼承或遵循文字輸入型別的 class(名稱與宣告範圍)。
    static func uikitInputClasses(in file: SourceFile) -> [(name: String, body: SourceSlice)] {
        let tokens = file.tokens
        var depth = 0
        var result: [(String, SourceSlice)] = []
        for index in tokens.indices {
            if tokens[index].text == "{" { depth += 1 }
            if tokens[index].text == "}" { depth -= 1 }
            guard depth == 0, tokens[index].kind == .identifier, tokens[index].text == "class", index + 2 < tokens.count,
                  tokens[index + 1].kind == .identifier, tokens[index + 2].text == ":",
                  let open = tokens[index...].firstIndex(where: { $0.text == "{" }) else { continue }
            let inherited = tokens[(index + 3) ..< open]
            guard inherited.contains(where: { uikitInputTypes.contains($0.text) }), let close = SourceScanner.closer(of: open, in: tokens) else { continue }
            result.append((tokens[index + 1].text, SourceSlice(file: file.name, tokens: Array(tokens[index ... close]))))
        }
        return result
    }

    @Test("每個 UIKit 輸入元件的 tintColor 覆寫都回傳選取色 selectionTint")
    func uikitInputsUseLabelTint() {
        var inputs: [String] = []
        var violations: [String] = []
        for file in Self.sources() {
            for (name, body) in Self.uikitInputClasses(in: file) where !Self.isReadOnly(body) {
                inputs.append("\(file.name):\(name)")
                guard let override = body.matches("override var tintColor").first else {
                    violations.append("\(file.name):\(name) 沒有 tintColor 覆寫")
                    continue
                }
                let window = SourceSlice(file: file.name, tokens: Array(body.tokens[override.range.lowerBound...].prefix(24)))
                if !window.contains("get { UIColor.selectionTint }") { violations.append("\(file.name):\(override.line) getter 不是 UIColor.selectionTint") }
            }
            for hit in file.matches("*indicatorTint*") { violations.append("\(hit.location) 仍有 indicatorTint") }
        }
        #expect(inputs.count >= 2, "至少找得到聊天輸入框與終端機輸入元件(找到 \(inputs)),偵測規則失效")
        #expect(violations.isEmpty, "tint 改回傳 UIColor.selectionTint:\n\(violations.joined(separator: "\n"))")
    }

    /// 不可編輯的文字元件(聊天訊息)不是輸入元件，tint 另有規則。
    static func isReadOnly(_ body: SourceSlice) -> Bool { body.contains("isEditable = false") }

    @Test("聊天訊息的文字元件 tint 是綠色文字色:連結與拷貝的選取範圍都跟著它")
    func readingTextUsesAppAccentTint() throws {
        let file = try SourceScan.file("MarkdownTextSegmentView.swift")
        let reader = try #require(Self.uikitInputClasses(in: file).first { $0.name == "MarkdownSegmentTextView" })
        #expect(Self.isReadOnly(reader.body), "聊天訊息文字元件應該不可編輯")
        let override = try #require(reader.body.matches("override var tintColor").first, "聊天訊息文字元件要覆寫 tintColor")
        let window = SourceSlice(file: file.name, tokens: Array(reader.body.tokens[override.range.lowerBound...].prefix(24)))
        #expect(window.contains("get { textTint }"), "tint 由文字元件自己決定,不用系統文字色")
        #expect(reader.body.contains("var textTint: UIColor = PaletteColor.accentText.uiColor"), "Agent 泡泡上的連結用 accent-text(App 綠在灰泡泡上對比不足,#1559)")
        #expect(!reader.body.contains("linkTextAttributes"), "連結色跟著 tint,不另設")
    }

    @Test("每個 SwiftUI 文字輸入元件都各自套 inputFieldTint")
    func swiftUIInputsApplyInputFieldTint() {
        var found = 0
        var missing: [String] = []
        for file in Self.sources() where file.name != "InputFieldTint.swift" {
            for marker in ["TextField(", "SecureField(", "TextEditor("] {
                for match in file.matches(marker) {
                    found += 1
                    if !file.all.modifierChain(after: match).contains(".inputFieldTint()") { missing.append(match.location) }
                }
            }
        }
        #expect(found >= 10, "找到的 SwiftUI 輸入元件數量不對(\(found)),偵測規則失效")
        #expect(missing.isEmpty, "這些輸入元件沒有 .inputFieldTint():\n\(missing.joined(separator: "\n"))")
    }

    @Test("搜尋欄(.searchable)的輸入框 tint 經 UISearchTextField 外觀代理設成選取色")
    func searchFieldUsesLabelTint() throws {
        #expect(Self.sources().contains { $0.contains(".searchable(") }, "預期有畫面用 .searchable")
        let install = try SourceScan.file("InputFieldTint.swift")
        #expect(install.contains("UISearchTextField.appearance().tintColor = UIColor.selectionTint"))
    }

    @Test("輸入元件 tint 走 selectionTint,不直接引用 accent 或 ProminentFill")
    func inputTintIsNotAccent() {
        for file in Self.sources() {
            for hit in file.matches("*inputFieldTint*") {
                let sameLine = file.tokens.filter { $0.line == hit.line }
                let accent = sameLine.contains { $0.kind == .identifier && ($0.text.contains("accent") || $0.text.contains("ProminentFill")) }
                #expect(!accent, "\(hit.location) 輸入元件 tint 不用主色")
            }
        }
    }

    @Test("掃描:UIKit 輸入元件與 SwiftUI 輸入元件的偵測規則辨識得出來")
    func detectionRules() {
        let uikit = SourceFile(name: "S.swift", text: """
        final class Field: UITextView {
            override var tintColor: UIColor! {
                get { UIColor.label }
                set {}
            }
        }
        class Other: NSObject {}
        """)
        let classes = Self.uikitInputClasses(in: uikit)
        #expect(classes.map(\.name) == ["Field"])
        let swiftUI = SourceFile(name: "S.swift", text: """
        TextField("a", text: $a)
            .padding()
            .inputFieldTint()
        TextField("b", text: $b)
            .padding()
        """)
        let chains = swiftUI.matches("TextField(").map { swiftUI.all.modifierChain(after: $0).contains(".inputFieldTint()") }
        #expect(chains == [true, false])
    }
}
