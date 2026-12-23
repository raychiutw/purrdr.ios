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
        guard let shade = level.elevated ? token.elevatedShade : token.shade else { preconditionFailure("\(token) 沒有色值") }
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
        switch container {
        case .page: [.card, .box, .field, .disabledControl, .panel]
        case .chat: [.card, .box, .field, .disabledControl, .panel, .bubbleAgent, .bubbleUser]
        case .groupedList: [.card, .box, .field, .disabledControl, .listRow, .selectedRow]
        case .sheetList: [.card, .box, .field, .disabledControl, .listRow]
        case .sheet: [.card, .box, .field, .disabledControl, .panel]
        case .glass: [.card, .box, .field, .disabledControl]
        case .floating: [.card, .box]
        }
    }

    static let nestable: [Element] = [.card, .box, .field, .disabledControl]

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

    @Test("元件上的主要、次要與連結字看得清(增加對比 ≥ 7:1,連結 ≥ 4.5:1)", arguments: levels)
    func textContrast(level: Level) {
        var failures: Set<String> = []
        for placement in Self.placements(level) {
            let fill = placement.style.fill
            // 使用者泡泡與停用控制的字色各有自己的規則(`PaletteTests`)。
            guard fill != .bubbleUser else { continue }
            var texts: [(Token, Double)] = []
            if fill != .disabledFill { texts.append((.ink, level.appearance.isHighContrast ? 7 : 4.5)) }
            if fill != .bubbleAgent { texts.append((.inkSecondary, 4.5)) }
            if placement.style.tint == .accentText { texts.append((.accentText, 4.5)) }
            for (text, minimum) in texts {
                let ratio = Self.value(text, level).contrastRatio(with: Self.value(fill, level))
                if ratio < minimum { failures.insert("\(text.rawValue) 對 \(fill.rawValue):\(ratio)") }
            }
        }
        #expect(failures.isEmpty, "\(failures.sorted().joined(separator: "\n"))")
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
