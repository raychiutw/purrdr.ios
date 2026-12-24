import Testing

/// 每個呈現根都宣告容器(#1596):UIKit 或 Window 自己開的根看不到外面的環境值,popover 沿用呈現者的容器;
/// 沒宣告的話元件拿不到正確的底。sheet 與全螢幕由 `SheetTaskGuardTests` 要求 `.interruptionTask()`(它宣告 `.sheet`)。
@Suite("呈現根宣告容器")
struct PresentationContainerGuardTests {
    static let roots: Set<String> = ["UIHostingController", "UIHostingConfiguration", "WindowGroup", "popover"]
    static let declarations = [".appAppearance(", ".appContainer(", ".appGroupedList(", ".appSheetList(", ".interruptionTask("]

    static func findings(in file: SourceFile) -> [(match: SourceMatch, declared: Bool)] {
        let t = file.tokens
        var result: [(SourceMatch, Bool)] = []
        for i in t.indices where t[i].kind == .identifier && roots.contains(t[i].text) {
            var open = i + 1
            guard open < t.count, ["(", "{"].contains(t[open].text), let close = SourceScanner.closer(of: open, in: t) else { continue }
            if t[open].text == "(" { open = SourceScanner.skipClosures(from: close + 1, in: t) } else { open = close + 1 }
            let span = SourceSlice(file: file.name, tokens: Array(t[i ..< open]))
            result.append((SourceMatch(file: file.name, line: t[i].line, range: i ..< i + 1),
                           declarations.contains { span.contains($0) }))
        }
        return result
    }

    @Test("WindowGroup、UIKit 宿主與 popover 都宣告容器")
    func everyRootDeclares() {
        let all = (SourceScan.files(.features) + SourceScan.files(.app)).flatMap(Self.findings(in:))
        #expect(all.count >= 5, "掃不到呈現根(掃描規則壞了?)")
        let found = all.filter { !$0.declared }.map(\.match)
        #expect(found.isEmpty, "這些根的內容要套 .appAppearance() 或 .appContainer(_:):\n\(SourceScan.report(found))")
    }

    @Test("掃描:沒宣告的根會被抓到", arguments: [
        ("UIHostingController(rootView: Screen())", 1),
        ("UIHostingController(rootView: Screen().appAppearance())", 0),
        ("cell.contentConfiguration = UIHostingConfiguration { row }.margins(.all, 0)", 1),
        ("cell.contentConfiguration = UIHostingConfiguration { row.appContainer(.chat) }.margins(.all, 0)", 0),
        ("WindowGroup(for: Pane.self) { $w in View() }", 1),
        ("WindowGroup { Root().appAppearance() }", 0),
        ("a.popover(isPresented: $p) { Text(x) }", 1),
    ])
    func scanner(text: String, expected: Int) {
        #expect(Self.findings(in: SourceFile(name: "R.swift", text: text)).filter { !$0.declared }.count == expected)
    }
}
