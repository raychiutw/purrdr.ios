import Foundation
import PurrdrTestSupport
import Testing

/// 原始碼守門 helper 本身的測試(#673):遞迴、去註解、去字串、token 比對、行號。
@Suite("原始碼掃描 helper")
struct SourceScanTests {
    private func file(_ text: String) -> SourceFile { SourceFile(name: "Synthetic.swift", text: text) }

    @Test("行註解、區塊註解(含巢狀)裡的寫法不會命中")
    func commentsAreIgnored() {
        let source = file("""
        // Capsule() 在註解裡
        /* LinearGradient(
           /* 巢狀 */ Capsule() */
        let real = 1 /// Capsule()
        """)
        #expect(!source.contains("Capsule()"))
        #expect(!source.contains("LinearGradient"))
        #expect(source.contains("let real = 1"))
        #expect(source.comments.contains { $0.text.contains("Capsule()") })
    }

    @Test("字串字面值(含多行、raw、插值)是單一 token,內文不被當成程式碼")
    func stringsAreSingleTokens() {
        let source = file(##"""
        let a = "Capsule() .tint(.red)"
        let b = #"raw "quoted" Capsule()"#
        let c = """
        Capsule()
        .frame(width: 1)
        """
        let d = "x \(foo("nested ) Capsule()")) y"
        Text("kept")
        """##)
        #expect(!source.contains("Capsule()"))
        #expect(!source.contains(".tint(.red)"))
        #expect(!source.contains(".frame(width:"))
        #expect(source.contains(#"Text("kept")"#))
        #expect(source.contains(#"let a = "Capsule() .tint(.red)""#), "要找字串內容時 pattern 明確寫出字串字面值")
    }

    @Test("空白、換行與縮排不影響比對")
    func whitespaceDoesNotMatter() {
        let source = file("view\n    .frame(\n        width: 44\n    )\n.background (.bar)")
        #expect(source.contains(".frame(width: 44)"))
        #expect(source.contains(".frame( width : 44 )"))
        #expect(source.contains(".background(.bar)"))
    }

    @Test("identifier 要整個 token 相等,`*` 才是萬用字元")
    func identifiersMatchWholeTokensUnlessGlobbed() {
        let source = file("let errorTextColor = 1\nlet Capsules = 2")
        #expect(!source.contains("errorText"))
        #expect(source.contains("*errorText*"))
        #expect(source.contains("errorText*"))
        #expect(!source.contains("Capsule"))
        #expect(source.contains("Capsule*"))
    }

    @Test("字串 token 支援萬用字元")
    func stringGlob() {
        let source = file(#"Text("hosts.host.demo")"#)
        #expect(source.contains(#"Text("hosts.host.*")"#))
        #expect(!source.contains(#"Text("hosts.host")"#))
    }

    @Test("命中回報行號(跨行的命中以起頭那一行計),並可計次")
    func matchesReportLines() {
        let source = file("a\n.alert(x)\n\nb\n  .alert(\n y)\n")
        let hits = source.matches(".alert(")
        #expect(hits.map(\.line) == [2, 5])
        #expect(hits.map(\.location) == ["Synthetic.swift:2", "Synthetic.swift:5"])
        #expect(source.count(".alert(") == 2)
        #expect(source.matches("b .alert").map(\.line) == [4])
    }

    @Test("字串與區塊註解內的換行也算進後面 token 的行號")
    func linesAdvanceInsideStringsAndComments() {
        let source = file("let s = \"\"\"\nline1\nline2\n\"\"\"\nTarget()\n/* a\nb */ Other()")
        #expect(source.matches("Target()").map(\.line) == [5])
        #expect(source.matches("Other()").map(\.line) == [7])
    }

    @Test("宣告切片:取到對應的右大括號,大括號內的字串與註解不影響配對")
    func declarationSlice() throws {
        let source = file("""
        struct A {
            let x = "}"  // }
            func f() { if true { call() } }
        }
        struct B { let y = Capsule() }
        """)
        let a = try #require(source.declaration("struct", "A"))
        #expect(a.contains("call()"))
        #expect(!a.contains("Capsule()"))
        let b = try #require(source.declaration("struct", "B"))
        #expect(b.contains("Capsule()"))
        #expect(source.declaration("struct", "C") == nil)
    }

    @Test("大括號區塊:`.swipeActions(...) { }` 取到區塊,不吃到後面的區塊")
    func blocksAfterPattern() throws {
        let source = file("""
        Row().swipeActions(edge: .trailing, allowsFullSwipe: false) { Button("X", role: .destructive) { go() } }
        Other().contextMenu { Button("Y", role: .destructive) { go() } }
        """)
        let blocks = source.all.blocks(after: ".swipeActions")
        #expect(blocks.count == 1)
        #expect(try blocks.element(at: 0).contains("role: .destructive"))
        #expect(try blocks.element(at: 0).count("Button") == 1)
    }

    @Test("修飾鏈:取呼叫後接著的 .modifier,不含下一個語句")
    func modifierChain() throws {
        let source = file("""
        Text("A")
            .font(.body)
            .foregroundStyle(Color.primary)
        Text("B")
            .tint(.red)
        """)
        let hit = try #require(source.matches(#"Text("A")"#).first)
        let chain = source.all.modifierChain(after: hit)
        #expect(chain.contains(".foregroundStyle(Color.primary)"))
        #expect(!chain.contains(".tint(.red)"))
        #expect(!chain.contains("Text"))
    }

    @Test("修飾鏈起頭:往回越過小括號、大括號與成員存取,回傳最前面的識別字")
    func chainRoot() {
        let source = file("""
        VStack { Row() }
            .padding()
            .confirmationDialog("A") {}
        Button("X") { go() }
            .tint(.red)
            .accessibilityIdentifier("x")
            .confirmationDialog("B") {}
        Foo.bar(1).baz.confirmationDialog("C") {}
        Button { go() } label: { Image("x") }
            .disabled(true)
            .confirmationDialog("D") {}
        """)
        let roots = source.matches(".confirmationDialog").map { source.all.chainRoot(of: $0) }
        #expect(roots == ["VStack", "Button", "Foo", "Button"])
    }

    @Test("自訂條件命中:前面不是識別字的 .green")
    func predicateMatches() {
        let source = file("let a: Color = .green\nlet b = theme.green\nlet c = x ? .green : .red")
        let hits = source.all.matches { tokens, index in
            tokens[index].text == "." && index + 1 < tokens.count && tokens[index + 1].text == "green"
                && !(index > 0 && [.identifier, .number].contains(tokens[index - 1].kind))
        }
        #expect(hits.map(\.line) == [1, 3])
    }

    @Test("遞迴列出資料夾裡所有 Swift 檔,包含子資料夾,忽略其他副檔名")
    func recursesIntoSubfolders() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SourceScanTests-\(UUID().uuidString)")
        let nested = root.appending(path: "a/b")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "let top = 1".write(to: root.appending(path: "Top.swift"), atomically: true, encoding: .utf8)
        try "let deep = 2".write(to: nested.appending(path: "Deep.swift"), atomically: true, encoding: .utf8)
        try "let text = 3".write(to: nested.appending(path: "Notes.txt"), atomically: true, encoding: .utf8)
        let files = SourceScan.files(in: root)
        #expect(files.map(\.name) == ["Top.swift", "Deep.swift"])
        #expect(files.last?.contains("let deep = 2") == true)
    }

    @Test("真正的 target 掃得到檔案,掃描規則有效(不是空集合)")
    func scansRealTargets() throws {
        #expect(SourceScan.files(.features).count > 100)
        #expect(SourceScan.files(.core).count > 20)
        let topBar = try SourceScan.file("TopBarViews.swift")
        #expect(topBar.contains(".searchable("))
        #expect(throws: SourceScanError.self) { try SourceScan.file("NoSuchFile.swift") }
    }

    @Test("整檔切片的索引與固定字串快篩,結果和逐位置比對一樣(#1625)", arguments: [
        "Capsule()", ".frame(width:", "*Error*", "\"*.circle*\"", ".tint(", "Button(", "func body", "NoSuchThing()",
    ])
    func indexedMatchingEqualsLinearMatching(pattern: String) {
        var total = 0
        for source in SourceScan.files(.features) {
            var linear = source.all
            linear.index = nil
            let indexed = source.all.matches(pattern)
            #expect(indexed == linear.matches(pattern), "\(source.name) \(pattern)")
            total += indexed.count
        }
        #expect((total == 0) == (pattern == "NoSuchThing()"), "樣本要真的有命中:\(pattern) → \(total)")
    }

    @Test("token 原文一定是檔案原文的一段(固定字串快篩的前提)")
    func tokenTextsAreSubstringsOfTheSource() throws {
        for source in SourceScan.files(.features) + SourceScan.files(.core) {
            let text = try #require(source.all.index).text
            let missing = Set(source.tokens.map(\.text)).filter { !$0.isEmpty && !text.containsBytes($0) }
            #expect(missing.isEmpty, "\(source.name) \(missing)")
        }
    }
}
