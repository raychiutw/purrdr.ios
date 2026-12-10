import Foundation
import Testing

/// 帳號搬進設定 tab 的原始碼守門(#852、ADR-0025):四個 tab 沒有頭像鈕,也沒有帳號與設定 sheet;
/// 帳號頁與它的子頁在設定的同一個導覽堆疊裡。
@Suite("帳號在設定 tab")
struct AccountInSettingsUsageTests {
    @Test("四個 tab 都沒有頭像鈕(toolbar.account)")
    func noAccountButton() throws {
        for name in ["TopBarViews.swift", "TopLevelTabs.swift", "WindowViews.swift", "AgentListView.swift", "DataUsageView.swift", "FolderBrowserView.swift"] {
            let file = try SourceScan.file(name)
            #expect(!file.contains(#""toolbar.account""#), "\(name) 還有頭像鈕的識別碼")
            #expect(!file.contains("TopBarAccountButton"), "\(name) 還有頭像鈕")
            #expect(!file.contains("accountToolbarItem"), "\(name) 還有對話欄的頭像")
        }
        #expect(!(try SourceScan.file("TopBarModel.swift")).contains("AccountButtonPlacement"))
    }

    @Test("沒有帳號與設定 sheet:導覽根畫面不再有 accountCover、MemberView,也不開 .member sheet")
    func noAccountSheet() throws {
        let top = try SourceScan.file("TopNavigationView.swift")
        #expect(!top.contains("accountCover"), "帳號不再是滿版 modal")
        #expect(!top.contains("MemberView("), "帳號頁在設定 tab 的堆疊裡")
        #expect(!top.contains("sheet = .member"), "沒有 .member sheet")
        #expect(!top.contains("sheet == .member"), "沒有 .member sheet")
        #expect(!(try SourceScan.file("TopNavigationModel.swift")).contains("case member"), "TopLevelSheet 沒有 member")
        #expect(!(try SourceScan.file("MemberView.swift")).contains("public struct MemberView"), "帳號 sheet 已移除")
    }

    @Test("設定根頁有帳號卡,帳號頁與子頁都註冊在設定的導覽堆疊")
    func accountLivesInSettingsStack() throws {
        let tab = try SourceScan.file("SettingsTab.swift")
        #expect(tab.contains(#"accessibilityIdentifier("settings.accountCard")"#))
        for route in ["case .account:", "case .plus:", "case .pushDevices:", "case .signInMethods:", "case .signInDevices:"] {
            #expect(tab.contains(route), "設定的導覽目的地少了 \(route)")
        }
        #expect(tab.contains("NavigationLink(value: SettingsRoute.account)"), "已登入的帳號卡點了在同一個堆疊推入帳號頁")
        #expect(!tab.contains("accountEntry"), "登入、加入是 sheet(#1263),設定堆疊沒有沒登入流程的頁")
    }

    @Test("付費牆與設定的登入 sheet 都傳入 Plus(登入後可接著開通)")
    func signInSheetsReceivePlus() throws {
        #expect(try SourceScan.file("PlusView.swift").contains("SignInSheet(model: member, plus: model)"))
        #expect(try SourceScan.file("SettingsTab.swift").contains("SignInSheet(model: member, plus: plus)"))
    }

    @Test("帳號頁的子頁用路由推入(單一路徑模型),不在帳號頁裡另開 NavigationLink 目的地")
    func accountSubPagesUseRoutes() throws {
        let member = try SourceScan.file("MemberView.swift")
        for route in ["SettingsRoute.pushDevices", "SettingsRoute.signInMethods", "SettingsRoute.signInDevices"] {
            #expect(member.contains("NavigationLink(value: \(route))"), "帳號頁少了 \(route) 的列")
        }
        #expect(!member.contains("PushDevicesView(model: pushDevices"), "通知裝置頁由設定的目的地建立,帳號頁不直接建立")
    }
}
