import Foundation
import Testing
@testable import PurrdrFeatures

/// 主機相關頁依色票重畫(#1563):引導與指令區塊的卡片、指令框、步驟圓點各只有一個元件;連結與狀態讀色票。
@Suite("主機相關頁色票")
struct HostPaletteTests {
    @Test("引導、指令與說明卡片一律經共用的 guideCard", arguments: [
        ("AddHostGuideView.swift", 4),     // 手動輸入、密碼／私鑰、位址欄位、信任主機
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

    @Test("引導卡片建在泡泡外區塊的共用卡片底上,不另畫一個")
    func guideCardUsesTheSharedSurface() throws {
        let card = try #require(try SourceScan.file("GuideCard.swift").declaration("struct", "GuideCardModifier"))
        #expect(card.contains("raisedSurface("))
        #expect(!card.contains("background("))
    }

    @Test("步驟數字只有一個元件:accent 底配 on-accent 字", arguments: ["HostInstallStepsView.swift", "HostEditorView.swift"])
    func stepNumbersAreShared(file: String) throws {
        #expect(try SourceScan.file(file).matches("StepNumber(").count == 1, "\(file)")
        let number = try #require(try SourceScan.file("GuideCard.swift").declaration("struct", "StepNumber"))
        #expect(number.contains("foregroundStyle(.palette(.onAccent))"))
        #expect(number.contains("background(.palette(.accent), in: .circle)"))
    }

    /// 安裝頁在 grouped 清單(頁面底 `page`)裡,`surface-raised` 與頁面底同值,淺色會看不出卡片。
    @Test("安裝 sheet 裡的卡片用清單列底")
    func installSheetCardsUseListSurface() throws {
        #expect(try SourceScan.file("HostServiceInstallView.swift").matches(".environment(\\.guideCardSurface, .surfaceList)").count == 1)
        #expect(try SourceScan.file("GuideCard.swift").contains("static let defaultValue = PaletteToken.surfaceRaised"))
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

    /// 白字底的圖示色送給後台,不是畫面用色;值仍固定是淺色主色。
    @Test("推播主機圖示送後台的色值不變")
    func pushIconHexStays() {
        #expect(PushHostIconColor.accent == "#6DB19A")
    }
}
