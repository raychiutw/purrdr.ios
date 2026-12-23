import Foundation
import Testing

/// 清單列底只有一條路(#1562):清單套共用容器(`appGroupedList()`／`appSheetList()`),列底用 `listRowSurface()`
/// (顏色由容器決定),不自己指定。尚未改色的檔案沿用 `PaletteColorUsageTests.pending`,不另開例外。
@Suite("清單容器守門")
struct ListContainerGuardTests {
    struct Violation: Equatable { var line: Int; var rule: String }

    static func violations(in file: SourceFile) -> [Violation] {
        let tokens = file.tokens
        var result: [Violation] = []
        for index in tokens.indices where tokens[index].kind == .identifier && ["List", "Form"].contains(tokens[index].text) {
            var cursor = index + 1
            guard cursor < tokens.count, ["(", "{"].contains(tokens[cursor].text) else { continue }
            if tokens[cursor].text == "(", let close = SourceScanner.closer(of: cursor, in: tokens) { cursor = close + 1 }
            guard cursor < tokens.count, tokens[cursor].text == "{",
                  let end = SourceScanner.closer(of: cursor, in: tokens) else { continue }
            let body = SourceSlice(file: file.name, tokens: Array(tokens[cursor...end]))
            let containers = containers(after: end + 1, in: tokens)
            if containers.isEmpty { result.append(Violation(line: tokens[index].line, rule: "沒有共用容器")) }
            if containers.contains("appGroupedList") && !body.contains(".listRowSurface()") {
                result.append(Violation(line: tokens[index].line, rule: "grouped 清單沒有 listRowSurface()"))
            }
            // sheet 的系統玻璃是半透明的,系統預設列底上的次要字對比不固定(深色實測 3.5:1),列底一律不透明色票。
            if containers.contains("appSheetList") && !body.contains(".listRowSurface()") {
                result.append(Violation(line: tokens[index].line, rule: "sheet 清單沒有 listRowSurface()"))
            }
        }
        for match in file.matches(".listRowBackground(") {
            let argument = SourceSlice(file: file.name, tokens: Array(tokens[match.range.upperBound...].prefix(3)))
            if !argument.contains("Color.clear") && !argument.contains("ListRowSurfaceBackground") {
                result.append(Violation(line: tokens[match.range.lowerBound].line, rule: "自己指定列底"))
            }
        }
        return result
    }

    /// 清單右大括號之後的修飾鏈(含往外層走:`Group`／`if`／`else` 分支外面套的容器也算)。
    private static func containers(after start: Int, in tokens: [SourceToken]) -> Set<String> {
        var found: Set<String> = []
        var cursor = start
        func skipGroup() {
            if cursor < tokens.count, ["(", "{"].contains(tokens[cursor].text),
               let close = SourceScanner.closer(of: cursor, in: tokens) { cursor = close + 1 }
        }
        while cursor < tokens.count {
            let text = tokens[cursor].text
            if text == "." , cursor + 1 < tokens.count {
                let name = tokens[cursor + 1].text
                if name == "appGroupedList" || name == "appSheetList" { found.insert(name) }
                cursor += 2
                skipGroup(); skipGroup()
            } else if text == "}" {
                cursor += 1
            } else if text == "else" {
                cursor += 1
                while cursor < tokens.count, tokens[cursor].text != "{" { cursor += 1 }
                skipGroup()
            } else if text == "#" {
                // `#if os(iOS)`／`#else`／`#endif`
                let directive = cursor + 1 < tokens.count ? tokens[cursor + 1].text : ""
                cursor += 2
                if directive == "if" { cursor += 1; skipGroup() }
            } else {
                break
            }
        }
        return found
    }

    /// sheet 清單還沒套列底的檔案,各屬其他票;改乾淨就從這裡拿掉(只能縮小)。
    static let pendingSheetRows: Set<String> = [
        // 新裝置核准的兩個 sheet(#904 的畫面,不在 #1561 名單)。
        "DeviceApprovalViews.swift",
    ]

    @Test("清單都套共用容器與共用列底、沒有自己指定列底")
    func listsUseSharedContainer() {
        var found: [String] = []
        var scanned = 0
        for file in SourceScan.files(.features)
        where !PaletteColorUsageTests.pending.contains(file.name) && file.name != "ListRowSurface.swift" {
            scanned += file.count("listRowSurface()")
            var violations = Self.violations(in: file)
            if Self.pendingSheetRows.contains(file.name) {
                #expect(violations.contains { $0.rule == "sheet 清單沒有 listRowSurface()" }, "\(file.name) 已改好,請從待改名單移除")
                violations.removeAll { $0.rule == "sheet 清單沒有 listRowSurface()" }
            }
            found += violations.map { "\(file.name):\($0.line) \($0.rule)" }
        }
        #expect(scanned >= 10, "掃描器找不到清單(掃描規則壞了?)")
        #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
    }

    @Test("掃描器:缺容器、缺列底、自訂列底各自認得出來;外層與 #if 裡的容器算數", arguments: [
        ("List { Text(a) }", ["沒有共用容器"]),
        ("List { Text(a) }.appGroupedList()", ["grouped 清單沒有 listRowSurface()"]),
        ("List { Text(a).listRowSurface() }.appGroupedList()", []),
        ("List { Text(a) }.appSheetList()", ["sheet 清單沒有 listRowSurface()"]),
        ("List { Text(a).listRowSurface() }.appSheetList()", []),
        ("Group { if x { List(selection: s) { a.listRowSurface() } } else { List { a.listRowSurface() } } }\n#if os(iOS)\n.listStyle(.insetGrouped)\n.appGroupedList()\n#endif", []),
        ("List { a.listRowBackground(Color.red).listRowSurface() }.appSheetList()", ["自己指定列底"]),
        ("List { a.listRowBackground(Color.clear).listRowSurface() }.appSheetList()", []),
    ])
    func scanner(source: String, rules: [String]) {
        #expect(Self.violations(in: SourceFile(name: "Synthetic.swift", text: source)).map(\.rule) == rules)
    }
}
