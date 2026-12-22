import Foundation
import Testing
@testable import PurrdrFeatures

/// 設定與帳號頁依色票重畫(#1562):grouped 清單(頁面底 `page`)的列底與聊天列表一樣是 `surface-list`;
/// 白底清單(`appSheetList`:登入／加入、歡迎頁、Plus 頁)在淺色增加對比時白列會消失,列底用 `surface-field`。
@Suite("設定與帳號頁色票")
struct SettingsPaletteTests {
    @Test("設定樹的清單列底套 listRowSurface(加在內容上,加在 List 上沒有作用)", arguments: [
        ("SettingsTab.swift", 1),                // 設定根頁
        ("GeneralSettingsPages.swift", 1),       // 支援、Demo 模式、關於(SettingsPageList)
        ("LiveActivitySettingsPage.swift", 1),
        ("MemberView.swift", 4),                 // 帳號、登入與裝置、合併確認、刪除前處理訂閱
        ("PushDevicesSection.swift", 1),
        ("ThirdPartyLicensesView.swift", 2),     // 授權清單頁與全文 sheet
        ("SkeletonView.swift", 1),               // 帳號頁載入骨架
    ])
    func settingsListsUseListSurface(file: String, count: Int) throws {
        let source = try SourceScan.file(file)
        #expect(source.matches(".listRowSurface()").count == count, "\(file)")
    }

    @Test("白底清單列底套 sheetListRowSurface(surface-field)", arguments: [
        ("AccountEntryViews.swift", 3), ("WelcomeView.swift", 1), ("PlusView.swift", 1),
    ])
    func plainListsUseFieldSurface(file: String, count: Int) throws {
        let source = try SourceScan.file(file)
        #expect(source.matches(".sheetListRowSurface()").count == count, "\(file)")
        #expect(source.matches(".appSheetList()").count == count, "\(file)")
        #expect(source.matches(".listRowSurface()").isEmpty, "\(file)")
    }

    /// 系統 `LabeledContent` 的值是半透明次要色,在灰列底上只有約 3:1。
    @Test("兩種列底都把 LabeledContent 的值換成 ink-secondary")
    func labeledValuesUseInkSecondary() throws {
        let source = try SourceScan.file("ListRowSurface.swift")
        #expect(source.matches(".labeledContentStyle(ListRowLabeledContentStyle())").count == 2)
        let style = try #require(source.declaration("struct", "ListRowLabeledContentStyle"))
        #expect(style.contains("configuration.content.foregroundStyle(.palette(.inkSecondary))"))
    }

    @Test("清單內的一般動作:文字是 ink,圖示是 App 綠;破壞性是 destructive")
    func listActionsUseTokens() throws {
        let style = try SourceScan.file("ListActionStyle.swift")
        let action = try #require(style.declaration("struct", "ListActionLabelStyle"))
        #expect(action.contains("configuration.title.foregroundStyle(.palette(.ink))"))
        #expect(action.contains("colorScheme == .dark ? .palette(.accentText) : .palette(.accent)"),
                "淺色沿用 App 綠;深色的 accent 在增加對比時是深綠,改用 accent-text(一般深色同值)")
        let destructive = try #require(style.declaration("struct", "DestructiveListActionLabelStyle"))
        #expect(destructive.count("foregroundStyle(.palette(.destructive))") == 2)
    }

    /// 灰底列上系統預設的連結綠只有約 1.9:1。
    @Test("設定清單列裡的連結文字用 accent-text", arguments: [
        ("PlusView.swift", 2), ("WelcomeView.swift", 1), ("ThirdPartyLicensesView.swift", 1),
    ])
    func linksUseAccentText(file: String, count: Int) throws {
        let source = try SourceScan.file(file)
        #expect(source.matches(".foregroundStyle(.palette(.accentText))").count == count, "\(file)")
    }
}
