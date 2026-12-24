import Testing

/// 整頁空狀態一律經 `scrollableEmptyState()`(#1596、#1580):大標題加放不下的空狀態在最大字級會反覆重排、
/// 卡住主執行緒。清單列、捲動容器裡與疊在清單上的覆蓋層本來就不參與那段排版,不算整頁。
@Suite("整頁空狀態可捲")
struct EmptyStateGuardTests {
    /// 在這些東西的大括號裡不是整頁版面。
    static let hosts: Set<String> = ["List", "Form", "Section", "ScrollView", "LazyVStack", "overlay"]
    /// 修飾鏈上有這些:本身可捲,或是清單列。
    static let fine: Set<String> = ["scrollableEmptyState", "clearRow", "plainRow"]

    /// 違規的行號。
    static func violations(in file: SourceFile) -> [Int] {
        let tokens = file.tokens

        /// 包住 `index` 的大括號,由外到內。
        func braces(around index: Int) -> [Int] {
            tokens.indices.prefix(index).filter { tokens[$0].text == "{" && (SourceScanner.closer(of: $0, in: tokens) ?? -1) > index }
        }

        /// 大括號屬於哪個呼叫:`List {`、`Section("a") {`、`.overlay(alignment: .top) {`。
        func owner(of brace: Int) -> String {
            var cursor = brace - 1
            if cursor >= 0, tokens[cursor].text == ")" {
                var depth = 0
                while cursor >= 0 {
                    if tokens[cursor].text == ")" { depth += 1 }
                    if tokens[cursor].text == "(" { depth -= 1; if depth == 0 { break } }
                    cursor -= 1
                }
                cursor -= 1
            }
            return cursor >= 0 ? tokens[cursor].text : ""
        }

        func chain(after start: Int) -> Set<String> {
            var cursor = start + 1
            var found: Set<String> = []
            func skipGroups() {
                while cursor < tokens.count, ["(", "{"].contains(tokens[cursor].text),
                      let close = SourceScanner.closer(of: cursor, in: tokens) { cursor = close + 1 }
            }
            skipGroups()
            while cursor + 1 < tokens.count {
                if tokens[cursor].text == "." {
                    found.insert(tokens[cursor + 1].text)
                    cursor += 2
                } else if tokens[cursor + 1].text == ":" {
                    cursor += 2 // 第二個以後的尾隨閉包(`actions: { … }`)。
                } else {
                    break
                }
                skipGroups()
            }
            return found
        }

        /// 只被覆蓋層(或另一個這樣的屬性)取用的 View 屬性。
        func onlyOverlaid(at index: Int, seen: Set<String>) -> Bool {
            for brace in braces(around: index).reversed() {
                // `var name: some View {`
                guard brace >= 5, tokens[brace - 1].text == "View", tokens[brace - 2].text == "some",
                      tokens[brace - 3].text == ":", tokens[brace - 5].text == "var" else { continue }
                let name = tokens[brace - 4].text
                guard name != "body", !seen.contains(name) else { return false }
                let uses = tokens.indices.filter { $0 != brace - 4 && tokens[$0].kind == .identifier && tokens[$0].text == name }
                return !uses.isEmpty && uses.allSatisfy { use in
                    braces(around: use).contains { hosts.contains(owner(of: $0)) } || onlyOverlaid(at: use, seen: seen.union([name]))
                }
            }
            return false
        }

        return tokens.indices.filter { index in
            tokens[index].kind == .identifier && tokens[index].text == "ContentUnavailableView"
                && !braces(around: index).contains { hosts.contains(owner(of: $0)) }
                && chain(after: index).isDisjoint(with: fine)
                && !onlyOverlaid(at: index, seen: [])
        }.map { tokens[$0].line }
    }

    @Test("每個整頁空狀態都接 scrollableEmptyState()")
    func fullPageEmptyStatesScroll() {
        var scanned = 0
        var found: [String] = []
        for file in SourceScan.files(.features) {
            scanned += file.count("ContentUnavailableView")
            found += Self.violations(in: file).map { "\(file.name):\($0)" }
        }
        #expect(scanned >= 30, "掃描器找不到空狀態(掃描規則壞了?)")
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }

    @Test("掃描器認得整頁、清單列、覆蓋層與只被覆蓋層取用的屬性", arguments: [
        ("var body: some View { ContentUnavailableView(\"a\", systemImage: \"b\").padding() }", 1),
        ("var body: some View { ContentUnavailableView(\"a\", systemImage: \"b\").scrollableEmptyState() }", 0),
        ("var body: some View { ContentUnavailableView { a } actions: { b }.padding() }", 1),
        ("var body: some View { ContentUnavailableView { a } actions: { b }.scrollableEmptyState() }", 0),
        ("var body: some View { List { Section { ContentUnavailableView(\"a\") } } }", 0),
        ("var body: some View { list.overlay { if x { ContentUnavailableView.search(text: q) } } }", 0),
        ("var body: some View { list.overlay { hint } }\n var hint: some View { ContentUnavailableView(\"a\") }", 0),
        ("var body: some View { VStack { hint } }\n var hint: some View { ContentUnavailableView(\"a\") }", 1),
    ])
    func scanner(source: String, count: Int) {
        #expect(Self.violations(in: SourceFile(name: "Synthetic.swift", text: source)).count == count, "\(source)")
    }
}
