import PurrdrCore
@testable import PurrdrDesign
import Testing

/// 角色 × 容器的底色規則(#1596):任何元件放在任何容器(含一層巢狀)都分得出來、上面的字看得清,
/// 四種外觀 × 一般與 elevated。
@Suite("容器決定底色")
struct SurfaceRuleTests {
    enum Appearance: CaseIterable {
        case light, dark, lightHighContrast, darkHighContrast
        var isHighContrast: Bool { self == .lightHighContrast || self == .darkHighContrast }
    }

    struct Level: CustomTestStringConvertible {
        var appearance: Appearance
        var elevated: Bool
        var testDescription: String { "\(appearance) elevated=\(elevated)" }
    }

    static let levels = Appearance.allCases.flatMap { [Level(appearance: $0, elevated: false), Level(appearance: $0, elevated: true)] }

    static func value(_ token: Token, _ level: Level) -> ThemeColor {
        let shade = level.elevated ? token.elevatedShade : token.shade
        let rgb = switch level.appearance {
        case .light: shade.light
        case .dark: shade.dark
        case .lightHighContrast: shade.lightHighContrast
        case .darkHighContrast: shade.darkHighContrast
        }
        return ThemeColor(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// 系統玻璃疊出來的顏色算不出來,取模擬器截圖量到的範圍(同 `PaletteTests.glassCards`)。
    static func glass(_ appearance: Appearance) -> [ThemeColor] {
        let hexes = switch appearance {
        case .light: ["FAFAFA", "FDFDFD"]
        case .lightHighContrast: ["FBFBFB", "FEFEFE"]
        case .dark: ["1F1F1F", "232323"]
        case .darkHighContrast: ["1D1D1D", "1F1F1F"]
        }
        return hexes.compactMap { ThemeColor(hex: "#" + $0) }
    }

    /// 容器本身墊在元件下面的顏色。
    static func fills(of container: Container, _ level: Level) -> [ThemeColor] {
        switch container {
        case .page, .groupedList: [value(.page, level)]
        // sheet 的系統底約等於系統背景。
        case .chat, .sheet, .sheetList: [value(.surfaceChat, level)]
        case .glass: glass(level.appearance)
        // 浮層蓋在不知道是什麼的內容上。
        case .floating: [value(.page, level), value(.surfaceChat, level), value(.surfaceList, level), value(.bubbleAgent, level)]
        }
    }

    /// 每種容器裡實際會放的元件。
    static func elements(in container: Container) -> [Element] {
        Element.allCases.filter { !absent(from: container).contains($0) }
    }

    /// 這種容器裡不會出現的元件。用排除表:新增的元件預設要在每個容器通過。
    static func absent(from container: Container) -> Set<Element> {
        let lists: Set<Element> = [.listRow, .selectedRow]
        let bubbles: Set<Element> = [.bubbleAgent, .bubbleUser]
        return switch container {
        case .chat: lists
        case .page, .sheet: lists.union(bubbles)
        case .groupedList: bubbles.union([.panel])
        // 選取列只在 grouped 側欄。
        case .sheetList: bubbles.union([.panel, .selectedRow])
        case .glass: lists.union(bubbles).union([.panel])
        case .floating: lists.union(bubbles).union([.panel, .field, .disabledControl])
        }
    }

    /// 能放進另一塊裡的元件:列、泡泡與面板只直接放在容器上。
    static let nestable = Element.allCases.filter { ![.listRow, .selectedRow, .bubbleAgent, .bubbleUser, .panel].contains($0) }

    /// 不到門檻的組合,記實測下限:變差或已達門檻都紅。
    struct Floor {
        var text: Token
        var fill: Token
        var levels: [Appearance]
        var elevated = [false, true]
        var floor: Double
        var reason: String
    }

    static let textFloors: [Floor] = []

    static func floor(_ text: Token, _ fill: Token, _ level: Level) -> Floor? {
        textFloors.first {
            $0.text == text && $0.fill == fill && $0.levels.contains(level.appearance) && $0.elevated.contains(level.elevated)
        }
    }

    static func expect(_ ratio: Double, minimum: Double, floor: Floor?, _ label: String, into failures: inout Set<String>) {
        let measured = (ratio * 100).rounded(.down) / 100
        if let floor {
            if ratio < floor.floor { failures.insert("例外變差:\(label) 從 \(floor.floor) 掉到 \(measured)") }
            if ratio >= minimum { failures.insert("例外已過期:\(label) 是 \(measured)") }
        } else if ratio < minimum {
            failures.insert("\(label):\(measured) < \(minimum)")
        }
    }

    struct Placement {
        var name: String
        var style: SurfaceStyle
        var below: [ThemeColor]
    }

    /// 全部組合:容器 × 元件,再往裡一層。
    static func placements(_ level: Level) -> [Placement] {
        var result: [Placement] = []
        for container in Container.allCases {
            for element in elements(in: container) {
                let style = surfaceStyle(for: element, on: Backdrop(container), in: container)
                // 選取列要分得出來的是旁邊的列,不是頁面底。
                let below = element == .selectedRow ? [value(.surfaceList, level)] : fills(of: container, level)
                result.append(Placement(name: "\(container).\(element)", style: style, below: below))
                guard element != .disabledControl else { continue }
                for child in nestable {
                    result.append(Placement(
                        name: "\(container).\(element).\(child)",
                        style: surfaceStyle(for: child, on: style.inner, in: container),
                        below: [value(style.fill, level)]))
                }
            }
        }
        return result
    }

    @Test("每一種組合都分得出來:底色 ≥ 1.1,或邊線 ≥ 1.1", arguments: levels)
    func distinguishable(level: Level) {
        var failures: [String] = []
        for placement in Self.placements(level) {
            for below in placement.below {
                let fill = Self.value(placement.style.fill, level).contrastRatio(with: below)
                let border = placement.style.border.map { Self.value($0, level).contrastRatio(with: below) } ?? 0
                if fill < 1.1, border < 1.1 { failures.append("\(placement.name):底色 \(fill)、邊線 \(border)") }
            }
        }
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    @Test("元件上的主要、次要與連結字看得清(增加對比字 ≥ 7:1,一般與連結 ≥ 4.5:1)", arguments: levels)
    func textContrast(level: Level) {
        var failures: Set<String> = []
        for placement in Self.placements(level) {
            let fill = placement.style.fill
            // 使用者泡泡與停用控制的字色各有自己的規則(`PaletteTests`)。
            guard fill != .bubbleUser else { continue }
            let body = level.appearance.isHighContrast ? 7.0 : 4.5
            var texts: [(Token, Double)] = []
            if fill != .disabledFill { texts.append((.ink, body)) }
            if fill != .bubbleAgent { texts.append((.inkSecondary, body)) }
            if placement.style.tint == .accentText { texts.append((.accentText, 4.5)) }
            for (text, minimum) in texts {
                let ratio = Self.value(text, level).contrastRatio(with: Self.value(fill, level))
                Self.expect(ratio, minimum: minimum, floor: Self.floor(text, fill, level),
                            "\(text.rawValue) 對 \(fill.rawValue) \(level.appearance) elevated=\(level.elevated)", into: &failures)
            }
        }
        #expect(failures.isEmpty, "\(failures.sorted().joined(separator: "\n"))")
    }

    @Test("清單列上的主色勾勾與圖示(accent-tint)≥ 3:1", arguments: levels)
    func accentTintOnRows(level: Level) {
        var failures: Set<String> = []
        for container in [Container.groupedList, .sheetList] {
            let fill = surfaceStyle(for: .listRow, on: Backdrop(container), in: container).fill
            let ratio = Self.value(.accentTint, level).contrastRatio(with: Self.value(fill, level))
            Self.expect(ratio, minimum: 3, floor: nil, "accent-tint 對 \(fill.rawValue) \(level.appearance) elevated=\(level.elevated)", into: &failures)
        }
        #expect(failures.isEmpty, "\(failures.sorted().joined(separator: "\n"))")
    }

    /// 細的東西(文字、連結、狀態點、勾勾、列圖示)與系統 tint 同一個角色(使用者 2026-12-23):
    /// 淺色深綠;大面積填色才是 App 綠。
    @Test("系統 tint 就是 accent-text")
    func tintIsAccentText() {
        #expect(Token.accentTint.shade == Token.accentText.shade)
        #expect(Token.accentTint.elevatedShade == Token.accentText.elevatedShade)
        #expect(Token.accent.shade.light == 0x6DB19A, "大面積填色維持 App 綠")
    }

    /// 小面積的底墊在什麼上面;空的是「刻意和底同色」(挖空、外框另畫)。窮舉 switch:新增一種要在這裡回答。
    static func backgrounds(of mark: SurfaceMark) -> [Token] {
        switch mark {
        case .well: [.surfaceChat]
        case .chip: [.surfaceChat]
        case .tag: [.surfaceList]
        case .mediaBadge: []
        case .statusRing: []
        // 版面圖的方塊另有 `separator` 外框(`LayoutBlockSurface.border`),不靠底色分辨。
        case .layoutAgent, .layoutShell: []
        case .base: []
        }
    }

    @Test("小面積的底在它墊著的底上分得出來", arguments: levels)
    func marksAreDistinguishable(level: Level) {
        var failures: [String] = []
        for mark in SurfaceMark.allCases {
            for below in Self.backgrounds(of: mark) {
                let style = markStyle(mark, in: .chat)
                let ratio = Self.value(style.fill, level).contrastRatio(with: Self.value(below, level))
                if ratio < 1.1 { failures.append("\(mark) 對 \(below.rawValue) \(level.appearance) elevated=\(level.elevated):\(ratio)") }
            }
        }
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    @Test("挖空、外框按鈕與玻璃選項是同一個角色,半透明由容器決定")
    func baseFollowsTheContainer() {
        for container in Container.allCases {
            let style = markStyle(.base, in: container)
            #expect(style.fill == .surfaceChat)
            #expect(style.opacity == (container == .glass ? 0.55 : 1))
        }
    }

    @Test("沒宣告容器是獨立狀態:用帶邊線的安全樣式")
    func undeclaredIsSafe() {
        let context = SurfaceContext.undeclared
        #expect(context.container == nil)
        #expect(context.style(for: .card).border == .separator)
        #expect(context.style(for: .card).fill == .surfaceRaised)
    }

    @Test("沒宣告容器就放元件,除錯時明確失敗")
    func undeclaredFailsInDebug() async {
        await #expect(processExitsWith: .failure) { SurfaceContext.undeclared.requireDeclared() }
    }

    @Test("清單列底由容器決定:sheet 清單用欄位底")
    func rowsFollowTheContainer() {
        #expect(surfaceStyle(for: .listRow, on: .groupedList, in: .groupedList).fill == .surfaceList)
        #expect(surfaceStyle(for: .listRow, on: .sheetList, in: .sheetList).fill == .surfaceField)
    }

    @Test("列、卡片、玻璃、浮層上的卡片一定有邊線", arguments: [
        Backdrop.listRow, .sheetRow, .selectedRow, .card, .glass, .floating, .bubbleAgent,
    ])
    func nestedCardsHaveBorders(parent: Backdrop) {
        #expect(surfaceStyle(for: .card, on: parent, in: .groupedList).border == .separator)
    }

    @Test("按下的列:系統分隔線色疊在實際列底上(不透明)")
    func compositingKeepsTheRowUnderneath() {
        let line = RGBA(red: 0, green: 0, blue: 0, alpha: 0.5)
        let row = RGBA(red: 1, green: 0.5, blue: 0, alpha: 1)
        #expect(line.over(row) == RGBA(red: 0.5, green: 0.25, blue: 0, alpha: 1))
    }
}
