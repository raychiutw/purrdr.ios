import Foundation
import PurrdrCore
import Testing
@testable import PurrdrDesign
@testable import PurrdrFeatures

/// 主機相關頁依色票重畫(#1563):引導與指令區塊的卡片、指令框、步驟圓點各只有一個元件;連結與狀態讀色票。
@Suite("主機相關頁色票")
struct HostPaletteTests {
    @Test("引導、指令與說明卡片一律經共用的 guideCard", arguments: [
        ("AddHostGuideView.swift", 6),     // 手動輸入、密碼／私鑰、位址欄位、信任主機、完成頁通知兩卡
        ("HostInstallStepsView.swift", 3), // 系統勾選列、編號步驟、進階區
        ("TailscaleCheckView.swift", 1),
        ("AgentIntegrationViews.swift", 1),
    ])
    func cardsUseTheSharedCard(file: String, count: Int) throws {
        #expect(try SourceScan.file(file).matches(".guideCard(").count == count, "\(file)")
    }

    @Test("指令框只有一個元件:加邊線,深色時才和卡片分得出來", arguments: [
        "AddHostGuideView.swift", "AgentIntegrationViews.swift", "RelaySetupView.swift",
    ])
    func commandBoxesAreShared(file: String) throws {
        #expect(try SourceScan.file(file).matches(".commandBox()").count == 1, "\(file)")
        let card = try SourceScan.file("GuideCard.swift")
        let box = try #require(card.declaration("func", "commandBox"))
        #expect(box.contains("raisedSurface(cornerRadius: 12, bordered: true)"))
    }

    @Test("主機相關頁的文字連結用 accent-text", arguments: [
        ("AddHostGuideView.swift", 1),      // 網站上的完整說明
        ("HostEditorView.swift", 2),        // 安裝說明、成功打勾
        ("HostServiceUpdateView.swift", 1),
        ("RelayBindingSection.swift", 1),   // Create Token
    ])
    func linksUseAccentText(file: String, count: Int) throws {
        #expect(try SourceScan.file(file).matches(".foregroundStyle(.palette(.accentText))").count == count, "\(file)")
    }

    @Test("主機相關的左滑紅色用 redSwipeAction", arguments: ["ConnectionMethodsPage.swift", "PairedDevicesSection.swift"])
    func swipesUseRedSwipeAction(file: String) throws {
        #expect(try SourceScan.file(file).matches(".redSwipeAction()").count == 1, "\(file)")
    }

    /// 送給後台的圖示色不是畫面取色(走 `BrandHex`,來源是否如此由 `DesignBoundaryTests` 守);這裡驗值跟著表格的主色。
    @Test("推播主機圖示送後台的色值是表格主色的淺色值")
    func pushIconHexFollowsTable() {
        #expect(PushHostIconColor.accent == Token.accentTint.shade.light.hex)
    }
}

/// 引導卡片與指令框在每種容器裡都看得出來(#1563)。
@Suite("卡片底由容器決定")
struct CardSurfaceTests {
    enum Container: String, CaseIterable {
        case chat, groupedList, sheetList, glass

        var card: CardSurface {
            switch self {
            case .chat: .page
            case .groupedList: .groupedList
            case .sheetList: .sheetList
            case .glass: .glass
            }
        }

        /// 卡片下面的底:四種外觀 × 一般與 elevated;玻璃沒有算得出來的色,用量到的卡片底。
        func underlays() -> [(PaletteTests.Appearance, Bool, ThemeColor)] {
            if self == .glass {
                return PaletteTests.glassCards.flatMap { appearance, fills in
                    fills.compactMap { ThemeColor(hex: "#" + $0) }.map { (appearance, false, $0) }
                }
            }
            let base: PaletteToken = self == .groupedList ? .page : .surfaceChat
            return PaletteTests.levels.map { ($0.0, $0.1, PaletteTests.value(base, $0.0, elevated: $0.1)) }
        }
    }

    @Test("引導卡片的底或邊線和容器分得出來", arguments: Container.allCases)
    func cardStandsOut(container: Container) {
        for (appearance, elevated, underlay) in container.underlays() {
            let card = container.card
            let fill = PaletteTests.value(card.fill, appearance, elevated: elevated).contrastRatio(with: underlay)
            let border = PaletteTests.value(.separator, appearance, elevated: elevated).contrastRatio(with: underlay)
            #expect(fill >= 1.1 || (card.bordered && border >= 1.1), "\(container) \(appearance) elevated=\(elevated) 底 \(fill)")
        }
    }

    @Test("指令框在任何容器的卡片或清單列裡都分得出來", arguments: Container.allCases)
    func commandBoxStandsOut(container: Container) {
        for (appearance, elevated, _) in container.underlays() {
            let card = PaletteTests.value(container.card.fill, appearance, elevated: elevated)
            let border = PaletteTests.value(.separator, appearance, elevated: elevated).contrastRatio(with: card)
            #expect(border >= 1.1, "\(container) \(appearance) elevated=\(elevated) 邊線 \(border)")
        }
    }

    @Test("容器各自設定卡片底,卡片只讀環境值", arguments: [
        ("AppSurface.swift", "appGroupedList", ".environment(\\.cardSurface, .groupedList)"),
        ("AppSurface.swift", "appSheetList", ".environment(\\.cardSurface, .sheetList)"),
        ("FloatingGlass.swift", "floatingGlass", "environment(\\.cardSurface, .glass)"),
        ("GuideCard.swift", "guideCard", ".containerCardSurface(cornerRadius:"),
    ])
    func containersSetTheSurface(file: String, function: String, rule: String) throws {
        let declaration = try #require(try SourceScan.file(file).declaration("func", function))
        #expect(declaration.contains(rule), "\(file) \(function)")
    }

    @Test("步驟編號的放大有上限,大字級時編號在上、文字在下", arguments: ["HostInstallStepsView.swift", "HostEditorView.swift"])
    func numberedStepsAreShared(file: String) throws {
        #expect(try SourceScan.file(file).matches("NumberedStep(").count == 1, "\(file)")
        let step = try #require(try SourceScan.file("GuideCard.swift").declaration("struct", "NumberedStep"))
        #expect(step.contains("isAccessibilitySize") && step.contains("dynamicTypeSize(...DynamicTypeSize.accessibility1)"))
    }

    @Test("引導卡片的多行文字靠左")
    func guideCardsAreLeading() throws {
        let card = try #require(try SourceScan.file("GuideCard.swift").declaration("func", "guideCard"))
        #expect(card.contains("multilineTextAlignment(.leading)"))
    }
}
