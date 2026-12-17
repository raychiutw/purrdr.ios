import Foundation
import Testing

/// 功能模組的每個 sheet／fullScreenCover,要嘛是打斷的出口,要嘛宣告自己是任務(#1445、spec #1433)。
///
/// 系統同一時間只能呈現一個 sheet:頁面 sheet 開著時,最上層的出口開不出打斷,打斷會被吞掉或把頁面 sheet 擠掉。
/// 所以使用者叫出的 sheet 一律在內容套 `.interruptionTask()`(`InterruptionTaskModifier`):呈現期間算任務,
/// 打斷只進等待、由這個 sheet 裡的出口畫底部卡片,使用者點了才疊在它上面呈現。
///
/// 規則:`.sheet(` 與 `.fullScreenCover(` 的呼叫(含引數與尾隨閉包)裡要有 `.interruptionTask()`,
/// 或呼叫同檔宣告、本體含 `.interruptionTask()` 的 func／var(例:`ConnectionMethodsPage.addEditorSheet`)。
/// 出口:`struct InterruptionOutlet` 裡的 sheet 就是打斷的唯一出口,不算違規。
///
/// 豁免:在呼叫那行或上一行寫 `// sheetTask:exempt <原因> test:<測試函式名>`,`test:` 指的測試必須存在。
/// 暫時例外(`pendingMigration`):交給其他票遷移的最上層 sheet,每筆寫明票號;那個 sheet 不在了就紅,提醒把例外拿掉。
@Suite("每個 sheet 是出口或宣告任務")
struct SheetTaskGuardTests {
    struct Finding { var match: SourceMatch; var declared: Bool; var isOutlet: Bool; var exemptTest: String?; var span: SourceSlice }

    static let presenters: Set<String> = ["sheet", "fullScreenCover"]

    static let pendingMigration: [(file: String, pattern: String, reason: String)] = [
        ("TopNavigationView.swift", "$navigation.sheet", "#1444:歡迎頁改由打斷仲裁的最上層出口呈現"),
    ]

    static func findings(in file: SourceFile) -> [Finding] {
        let t = file.tokens
        let outlet = file.declaration("struct", "InterruptionOutlet")
        let outletLines = outlet.flatMap { slice in slice.tokens.first.map { $0.line ... slice.tokens.last!.line } }
        var result: [Finding] = []
        for i in t.indices where t[i].kind == .identifier && presenters.contains(t[i].text) {
            guard i + 1 < t.count, t[i + 1].text == "(", let close = SourceScanner.closer(of: i + 1, in: t), close > i + 2 else { continue }
            if i > 0, t[i - 1].kind == .identifier, ["func", "var", "let", "case"].contains(t[i - 1].text) { continue }
            let end = SourceScanner.skipClosures(from: close + 1, in: t)
            let span = SourceSlice(file: file.name, tokens: Array(t[i ..< end]))
            let declared = span.contains(".interruptionTask()") || helperDeclares(in: span, file: file)
            let exempt = file.comments.first { $0.text.contains("sheetTask:exempt") && ((t[i].line - 1) ... t[i].line).contains($0.line) }
            let test = exempt.flatMap { comment in
                comment.text.components(separatedBy: "test:").dropFirst().first?
                    .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).first.map(String.init)
            }
            result.append(Finding(
                match: SourceMatch(file: file.name, line: t[i].line, range: i ..< i + 1),
                declared: declared,
                isOutlet: outletLines?.contains(t[i].line) ?? false,
                exemptTest: exempt == nil ? nil : (test ?? ""),
                span: span))
        }
        return result
    }

    static func helperDeclares(in span: SourceSlice, file: SourceFile) -> Bool {
        let t = span.tokens
        return t.indices.contains { index in
            guard t[index].kind == .identifier, !presenters.contains(t[index].text) else { return false }
            let called = index + 1 < t.count && t[index + 1].text == "("
            let helper = called ? file.declaration("func", t[index].text) : file.declaration("var", t[index].text)
            guard let helper, helper.tokens.count > 2, helper.tokens[2].text == (called ? "(" : ":") else { return false }
            return helper.contains(".interruptionTask()")
        }
    }

    static func isPendingMigration(_ finding: Finding) -> Bool {
        pendingMigration.contains { $0.file == finding.match.file && finding.span.contains($0.pattern) }
    }

    static func violations(in file: SourceFile) -> [SourceMatch] {
        findings(in: file).filter { !$0.declared && !$0.isOutlet && $0.exemptTest == nil && !isPendingMigration($0) }.map(\.match)
    }

    @Test("功能模組的每個 sheet 是出口或套了 .interruptionTask()")
    func everySheetIsOutletOrDeclaresTask() {
        let files = SourceScan.files(.features)
        let all = files.flatMap(Self.findings(in:))
        #expect(all.count >= 30, "掃不到 sheet(掃描規則壞了?)")
        #expect(all.contains { $0.isOutlet }, "找不到 InterruptionOutlet 裡的出口 sheet")
        let testFiles = SourceScan.files(.featuresTests)
        let hollow = all.filter { finding in
            guard let name = finding.exemptTest else { return false }
            return name.isEmpty || !testFiles.contains { $0.contains("func \(name) (") }
        }.map(\.match)
        #expect(hollow.isEmpty, "豁免要寫 test:<測試函式名>,且那個測試要存在:\n\(SourceScan.report(hollow))")
        let found = files.flatMap(Self.violations(in:))
        #expect(found.isEmpty, "sheet 的內容要套 .interruptionTask()(見檔頭說明):\n\(SourceScan.report(found))")
    }

    @Test("暫時例外的 sheet 還在;不在了就把例外拿掉")
    func pendingMigrationsStillExist() {
        let files = SourceScan.files(.features)
        for entry in Self.pendingMigration {
            let present = files.filter { $0.name == entry.file }.flatMap(Self.findings(in:)).contains { $0.span.contains(entry.pattern) }
            #expect(present, "\(entry.file) 的 \(entry.pattern) 已遷移(\(entry.reason)),把它從 pendingMigration 拿掉")
        }
    }

    @Test("掃描:沒宣告任務的 sheet 會被抓到,套了 modifier、同檔 helper 宣告、出口與豁免會過")
    func scannerCatchesUndeclaredSheets() {
        func count(_ text: String, name: String = "T.swift") -> Int { Self.violations(in: SourceFile(name: name, text: text)).count }
        #expect(count(".sheet(isPresented: $p) { HelpSheet(topic: topic) }") == 1)
        #expect(count("content.sheet(item: $item) { item in\n Editor(item: item)\n}") == 1)
        #expect(count(".fullScreenCover(isPresented: $p) { Camera() }") == 1)
        #expect(count("fullScreenCover(item: item) { ImageViewer(item: $0) }") == 1)
        #expect(count(".sheet(isPresented: $p, onDismiss: next) { Panel() }") == 1)
        #expect(count(".sheet(isPresented: $p) { HelpSheet(topic: topic).interruptionTask() }") == 0)
        #expect(count(".sheet(item: $item) { item in\n NavigationStack { Editor(item: item) }\n .interruptionTask()\n}") == 0)
        #expect(count("""
        struct P: View {
            var body: some View { list.sheet(item: $item) { item in editor(item) } }
            func editor(_ item: Item) -> some View { NavigationStack { Text("x") }.interruptionTask() }
        }
        """) == 0)
        #expect(count("""
        struct P: View {
            var body: some View { list.sheet(item: $item) { item in editor(item) } }
            func editor(_ item: Item) -> some View { NavigationStack { Text("x") } }
        }
        """) == 1)
        #expect(count("struct InterruptionOutlet: ViewModifier {\n func body(content: Content) -> some View { content.sheet(item: $id) { Text(\"x\") } }\n}") == 0)
        #expect(count("// sheetTask:exempt 系統分享 test:someTest\n.sheet(isPresented: $p) { Share() }") == 0)
        #expect(count(".sheet(isPresented: $navigation.sheet) { Welcome() }", name: "TopNavigationView.swift") == 0)
        #expect(count(".sheet(isPresented: $navigation.sheet) { Welcome() }", name: "Other.swift") == 1)
        #expect(count("case sheet(Item)\nvar sheet: Item?\nfunc sheet(for x: Int) -> Int { x }") == 0)
        #expect(count("presenter.showSheet(AnyView(sheet()))") == 0)
    }

    @Test("掃描:豁免註記帶出指定的測試名,沒寫 test: 是空字串")
    func exemptionNamesTest() {
        let file = SourceFile(name: "E.swift", text: """
        // sheetTask:exempt 原因 test:someTest
        a.sheet(isPresented: $p) { A() }
        // sheetTask:exempt 只寫原因
        b.sheet(isPresented: $q) { B() }
        c.sheet(isPresented: $r) { C() }
        """)
        let found = Self.findings(in: file)
        #expect(found.map(\.exemptTest) == ["someTest", "", nil])
    }
}
