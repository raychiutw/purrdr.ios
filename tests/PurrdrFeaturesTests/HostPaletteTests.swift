import Foundation
import Testing
@testable import PurrdrDesign
@testable import PurrdrFeatures

/// 主機相關頁依色票重畫(#1563):引導與指令區塊的卡片、指令框、步驟圓點各只有一個元件;連結與狀態讀色票。
@Suite("主機相關頁色票")
struct HostPaletteTests {
    @Test("引導、指令與說明卡片一律經共用的 guideCard", arguments: [
        ("AddHostGuideView.swift", 10),    // 手動輸入、自己的位址、外部位址、密碼／私鑰、位址欄位、信任主機、信任 TLS 金鑰、完成頁通知兩卡、herdr 太舊的更新
        ("HostConnectionTestPage.swift", 1), // 信任 TLS 金鑰
        ("HostInstallStepsView.swift", 3),
        ("HostPairingRoute.swift", 1), // 配對方式二選一 // 系統勾選列、編號步驟、進階區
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
        #expect(box.contains(".box(cornerRadius: 12)"))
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
        #expect(PushHostIconColor.accent == Token.accent.shade.light.hex)
    }
}

/// 引導卡片與指令框的間距與版面(#1563);底色與邊線是否分得出來由 `SurfaceRuleTests` 對每種容器算。
@Suite("引導卡片與步驟")
struct GuideCardTests {
    @Test("容器各自宣告,卡片只說自己是卡片", arguments: [
        ("AppContainers.swift", "appGroupedList", ".appContainer(.groupedList)"),
        ("AppContainers.swift", "appSheetList", ".appContainer(.sheetList)"),
        ("FloatingGlass.swift", "floatingGlass", ".appContainer(.glass)"),
        ("GuideCard.swift", "guideCard", ".card(cornerRadius:"),
    ])
    func containersDeclareThemselves(file: String, function: String, rule: String) throws {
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
