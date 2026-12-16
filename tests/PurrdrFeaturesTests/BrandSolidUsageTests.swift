import Foundation
import Testing

/// 圖示與實心按鈕統一用 `brandSolid`(#1376):取自 `BrandColor.dark`(#6DB19A)、淺深色模式固定不變。
/// 實心鈕 = brandSolid 底加白色符號;清單列前圖示 = brandSolid。原始碼守門,prior art:`IconColorUsageTests`。
@Suite("品牌固定綠 brandSolid")
struct BrandSolidUsageTests {
    @Test("brandSolid 取自 BrandColor.dark,不隨外觀變、不是 AccentColor")
    func singleSource() throws {
        let file = try SourceScan.file("BrandSolid.swift")
        #expect(file.contains("Color(BrandColor.dark)"), "唯一來源是 BrandColor.dark")
        #expect(!file.contains("accentColor"), "不用 AccentColor")
        #expect(!file.contains("colorScheme"), "不隨外觀變")
    }

    @Test("brandSolid 實心按鈕:底是 brandSolid、符號白色,停用用中性樣式")
    func solidStyle() throws {
        let file = try SourceScan.file("BrandSolid.swift")
        let style = try #require(file.declaration("struct", "BrandSolidButtonModifier"), "找不到 BrandSolidButtonModifier")
        #expect(style.contains(".tint(.brandSolid)") || style.contains(".tint(Color.brandSolid)"))
        #expect(style.contains(".foregroundStyle(.white)") || style.contains(".foregroundStyle(Color.white)"))
        #expect(style.contains("DisabledProminentButtonStyle()"), "停用維持中性外觀")
    }

    @Test("右上確認 ✓、右上 ＋、送出鈕、停止鈕、面板確認都用 brandSolidButtonStyle")
    func solidButtonsShareStyle() throws {
        let confirm = try #require(try SourceScan.file("SheetCloseToolbar.swift").declaration("struct", "ModalConfirmToolbar"))
        #expect(confirm.contains("brandSolidButtonStyle()"))
        let plus = try #require(try SourceScan.file("TopBarViews.swift").declaration("struct", "TopBarPlusButton"))
        #expect(plus.contains("brandSolidButtonStyle()"))
        let composer = try SourceScan.file("ComposerView.swift")
        for name in ["ComposerSendButton", "ComposerStopButton"] {
            let body = try #require(composer.declaration("struct", name), "找不到 \(name)")
            #expect(body.contains("brandSolidButtonStyle()"), "\(name)")
            #expect(!body.contains("filledProminentButtonStyle()"), "\(name) 不再用主色填色")
        }
        #expect(try SourceScan.file("SlashPanelCard.swift").contains("brandSolidButtonStyle()"))
        let send = try #require(composer.declaration("struct", "ComposerSendButton"))
        #expect(send.contains(".tint(.white)") || send.contains(".tint(Color.white)"), "送出中的轉圈是白色")
    }

    @Test("清單列前圖示是 brandSolid:ListActionLabelStyle、清單共用 label style、檔案頁資料夾")
    func listIconsAreBrandSolid() throws {
        let action = try #require(try SourceScan.file("ListActionStyle.swift").declaration("struct", "ListActionLabelStyle"))
        #expect(action.contains("configuration.icon.foregroundStyle(Color.brandSolid)"))
        let icon = try #require(try SourceScan.file("IconMonochrome.swift").declaration("struct", "BrandIconLabelStyle"))
        #expect(icon.contains("configuration.icon.foregroundStyle(Color.brandSolid)"))
        let surface = try SourceScan.file("AppSurface.swift")
        for name in ["appGroupedList", "appSheetList"] {
            let body = try #require(surface.declaration("func", name))
            #expect(body.contains(".labelStyle(.brandIcon)"), "\(name)")
        }
        let folder = try SourceScan.file("FolderBrowserView.swift")
        #expect(folder.contains("entry.kind == .folder ? AnyShapeStyle(Color.brandSolid)"), "資料夾圖示")
        let method = try #require(try SourceScan.file("ConnectionMethodsPage.swift").declaration("struct", "ConnectionRowLabel"))
        #expect(method.contains(".foregroundStyle(Color.brandSolid)"), "連線方式列圖示")
    }

    @Test("破壞性動作圖示維持紅色,不被清單圖示色蓋掉")
    func destructiveStaysRed() throws {
        let style = try #require(try SourceScan.file("ListActionStyle.swift").declaration("struct", "DestructiveListActionLabelStyle"))
        #expect(style.contains("configuration.icon.foregroundStyle(Color.destructiveText)"))
    }
}
