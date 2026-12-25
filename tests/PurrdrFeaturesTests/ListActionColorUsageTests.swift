import Foundation
import Testing
@testable import PurrdrDesign

/// 清單裡的動作列顏色規則(#638、#639,spec #634)。原始碼守門,prior art:`ProminentFillUsageTests`。
/// 一般動作列:SwiftUI 的 List 會把 Button 自動染成主色,要明確 `.listAction()`(文字主要色、圖示次要色)。
/// 破壞性動作列:文字與圖示同一種紅,一律 `.destructiveListAction()`(`destructive`)。
/// 掃描器 `ListButtonScanner` 直接找 List／Section 內的 Button,新增的動作列會被自動發現,不用手動盤點。
@Suite("清單動作列顏色用法")
struct ListActionColorUsageTests {
    /// 已自己指定樣式的按鈕(主要動作、純圖示、自訂樣式)不吃 List 的 tint,不需要 `.listAction()`。
    /// `.buttonStyle(.plain)` 與 `.borderless` **不算**自己指定樣式(#639):前者包 `HostRowLabel` 的動作列顏色沒人檢查過,
    /// 後者在 List 裡仍吃 tint;這兩種要套 `.listAction()`,或在按鈕修飾鏈上寫 `// listAction:exempt <原因>`(註解,不是 token,由 `ListButton.hasComment` 找)。
    static let styledMarkers = [
        "listAction()", "filledProminentButtonStyle()", "*InlineButton(",
        ".buttonStyle(.bordered)", ".buttonStyle(.borderedProminent)", ".buttonStyle(.glass)",
        ".buttonStyle(.glassProminent)", ".buttonStyle(.pressable*", ".buttonStyle(ComposerCircleButtonStyle",
        ".buttonStyle(NeutralDisabledSendButtonStyle", ".buttonStyle(TerminalKeyButtonStyle",
    ]

    static func isStyled(_ button: ListButton) -> Bool {
        styledMarkers.contains { button.text.contains($0) } || button.hasComment(containing: "listAction:exempt")
    }

    static let redLiterals = [".foregroundStyle(.red)", "Color.red", ".tint(.red)", "foregroundColor(.red)"]

    // MARK: - 一般動作列

    @Test("清單內的一般動作 Button 都套 listAction(自動掃描)")
    func actionRowsUseListAction() {
        let buttons = ListButtonScanner.listButtons()
        #expect(buttons.count > 20, "掃描器找不到清單內的 Button(掃描規則壞了?)")
        let violations = buttons.filter { !$0.isDestructive && !$0.isCancel && !Self.isStyled($0) }.map(\.location)
        #expect(violations.isEmpty, "清單動作列要加 .listAction()(或指定樣式、或寫 // listAction:exempt 原因):\n\(violations.joined(separator: "\n"))")
    }

    @Test("帳號與設定頁的一般 Button 都套 listAction")
    func settingsButtonsUseListAction() throws {
        let settings = try SourceScan.file("SettingsView.swift")
        let buttons = settings.matches("Button(").filter { !($0.range.lowerBound > 0 && settings.tokens[$0.range.lowerBound - 1].text == ".") }
        #expect(!buttons.isEmpty, "SettingsView.swift 找不到 Button(掃描規則壞了?)")
        var violations: [String] = []
        for match in buttons {
            let close = try #require(SourceScanner.closer(of: match.range.upperBound - 1, in: settings.tokens))
            let arguments = SourceSlice(file: settings.name, tokens: Array(settings.tokens[match.range.upperBound - 1 ... close]))
            if arguments.contains("role:") { continue }
            let window = settings.tokens[match.range.lowerBound...].prefix { $0.line <= match.line + 12 }
            if !SourceSlice(file: settings.name, tokens: Array(window)).contains(".listAction()") {
                violations.append(match.location)
            }
        }
        #expect(violations.isEmpty, "設定頁的動作 Button 要加 .listAction():\n\(violations.joined(separator: "\n"))")
    }

    // MARK: - 破壞性動作列(#639)

    @Test("清單內的破壞性 Button 用 destructiveListAction:文字與圖示同為 destructive,不套 listAction、不寫死紅色")
    func destructiveRowsUseDestructiveListAction() {
        let destructive = ListButtonScanner.listButtons().filter(\.isDestructive)
        #expect(destructive.count >= 5, "掃描器找不到清單內的破壞性 Button")
        var violations: [String] = []
        for button in destructive {
            if !button.text.contains(".destructiveListAction()") {
                violations.append("\(button.location) 缺 .destructiveListAction()")
            }
            if button.text.contains(".listAction()") {
                violations.append("\(button.location) 破壞性按鈕不可套 .listAction()(文字與圖示會不同色)")
            }
            if let literal = Self.redLiterals.first(where: { button.text.contains($0) }) {
                violations.append("\(button.location) 不要寫死 \(literal),紅色一律 destructive")
            }
        }
        #expect(violations.isEmpty, "\n\(violations.joined(separator: "\n"))")
    }

    @Test("List 外計算屬性裡的破壞性 Button(被 List 內引用)也要 destructiveListAction,Reset Statistics 不漏(#849)")
    func destructiveButtonsInComputedPropertiesUseDestructiveListAction() {
        let buttons = ListButtonScanner.computedPropertyButtons().filter(\.isDestructive)
        #expect(buttons.contains { $0.file == "DataUsageView.swift" }, "掃描器找不到流量頁的 Reset Statistics(掃描規則壞了?)")
        let violations = buttons.filter { !$0.text.contains(".destructiveListAction()") }.map(\.location)
        #expect(violations.isEmpty, "計算屬性裡的破壞性 Button 要加 .destructiveListAction():\n\(violations.joined(separator: "\n"))")
    }

    @Test("destructiveListAction 的實作:文字與圖示都是 destructive")
    func destructiveStyleColorsTitleAndIcon() throws {
        let file = try SourceScan.file("ListActionStyle.swift")
        let style = try #require(file.declaration("struct", "DestructiveListActionLabelStyle"))
        #expect(style.contains("configuration.title.foregroundStyle(.palette(.destructive))"))
        #expect(style.contains("configuration.icon.foregroundStyle(.palette(.destructive))"))
    }

    // MARK: - 掃描器本身(mutation:規則被破壞時守門要轉紅)

    private static func scan(_ source: String) -> [ListButton] {
        ListButtonScanner.scan(SourceFile(name: "Synthetic.swift", text: source))
    }

    @Test("掃描器:清單內沒套 listAction 的 Button 會被認為違規,套了就過")
    func scannerFlagsUnstyledListButton() {
        let bad = Self.scan("""
        List {
            Section {
                Button("Support") { open() }
                    .accessibilityIdentifier("x")
            }
        }
        """)
        #expect(bad.count == 1)
        #expect(bad.allSatisfy { !Self.isStyled($0) })
        let good = Self.scan("""
        List {
            Section {
                Button("Support") { open() }
                    .listAction()
            }
        }
        """)
        #expect(good.allSatisfy(Self.isStyled))
    }

    @Test("掃描器:帶 label 閉包、包 HostRowLabel 且 .buttonStyle(.plain) 的動作列要被檢查(#639)")
    func plainStyledLabelRowsAreChecked() {
        let bad = Self.scan("""
        List {
            Section {
                Button {
                    open()
                } label: {
                    HostRowLabel(title: "Add Your Own Host")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hosts.demo.addOwn")
            }
        }
        """)
        #expect(bad.count == 1)
        #expect(bad.allSatisfy { !Self.isStyled($0) }, ".plain 不能讓動作列跳過顏色檢查")
        let borderless = Self.scan("""
        List {
            Section {
                Button("Open") { open() }
                    .buttonStyle(.borderless)
            }
        }
        """)
        #expect(borderless.allSatisfy { !Self.isStyled($0) })
    }

    @Test("掃描器:行尾的 // listAction:exempt 註解讓按鈕通過,註解不在按鈕範圍內就不算")
    func exemptCommentsAreHonoured() throws {
        let exempt = Self.scan("""
        List {
            Button("Open") { open() } // listAction:exempt 系統樣式
        }
        """)
        #expect(try exempt.count == 1 && Self.isStyled(exempt.element(at: 0)))
        let elsewhere = Self.scan("""
        List {
            // listAction:exempt 寫在別處
            Row()
            Button("Open") { open() }
            Row()
        }
        """)
        #expect(try elsewhere.count == 1 && !Self.isStyled(elsewhere.element(at: 0)))
    }

    @Test("掃描器:被 List 內引用的計算屬性裡的 Button 會被找到,沒被引用或在系統容器裡的不算(#849)")
    func scannerFindsButtonsInComputedPropertiesReferencedFromList() {
        let source = """
        struct V: View {
            var body: some View {
                List {
                    Section {
                        resetButton
                    }
                }
            }

            private var resetButton: some View {
                Button("Reset", role: .destructive) { go() }
                    .accessibilityIdentifier("x")
            }

            private var unrelated: some View {
                Button("Other", role: .destructive) { go() }
            }

            private var menuOnly: some View {
                Menu {
                    Button("In menu", role: .destructive) { go() }
                }
            }
        }
        """
        let file = SourceFile(name: "Synthetic.swift", text: source)
        #expect(ListButtonScanner.scan(file).isEmpty, "既有的 scan 不包含計算屬性")
        let found = ListButtonScanner.scan(file, includingComputedProperties: true)
        #expect(found.count == 1)
        #expect(found.first?.isDestructive == true)
        #expect(found.first?.text.contains(".destructiveListAction()") == false)
    }

    @Test("掃描器:選單、swipe、對話框裡的 Button 由系統畫,不算清單列")
    func scannerSkipsSystemDrawnContainers() {
        let buttons = Self.scan("""
        List {
            Section {
                Menu {
                    Button("A") { a() }
                }
                Menu("M", content: {
                    Button("A2") { a() }
                })
                Row()
                    .swipeActions {
                        Button("B") { b() }
                    }
                    .contextMenu {
                        Button("C", role: .destructive) { c() }
                    }
            }
        }
        .alert("T", isPresented: $p) {
            Button("D", role: .destructive) { d() }
        }
        .confirmationDialog(
            "Title",
            isPresented: $q
        ) {
            Button("D2") { d() }
        }
        Button("Outside") { e() }
        """)
        #expect(buttons.isEmpty)
    }

    @Test("掃描器:破壞性按鈕缺 destructiveListAction、套 listAction、寫死紅色都辨識得出來")
    func scannerDetectsDestructiveMistakes() throws {
        let buttons = Self.scan("""
        Form {
            Section {
                Button("Remove", systemImage: "trash", role: .destructive) { go() }
                    .listAction()
                Button("Delete", role: .destructive) { go() }
                    .foregroundStyle(.red)
                Button("Clear", role: .destructive) { go() }
                    .destructiveListAction()
            }
        }
        """)
        #expect(buttons.count == 3)
        #expect(buttons.map { $0.text.contains(".destructiveListAction()") } == [false, false, true])
        #expect(try buttons.element(at: 0).text.contains(".listAction()"))
        #expect(try Self.redLiterals.contains { try buttons.element(at: 1).text.contains($0) })
    }
}
