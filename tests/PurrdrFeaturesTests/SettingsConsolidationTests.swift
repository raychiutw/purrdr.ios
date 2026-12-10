import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing
@testable import PurrdrFeatures

/// 設定動線 P18(#1266、spec #1260):通知只剩主機頁、外觀與 App 鎖就地、登入方式與裝置併頁、登入 Shell 全螢幕。
@Suite("設定收斂(P18)")
struct SettingsConsolidationTests {
    @Test("一般設定只剩要點進去的頁:即時動態、聊天與輸入、Demo 模式;通知、外觀、App 鎖不再是分類")
    func generalCategories() {
        #expect(
            GeneralSettingsCategory.categories(hasLiveActivity: true, hasDemo: true)
                == [.liveActivity, .chatAndInput, .demoMode])
        #expect(GeneralSettingsCategory.categories(hasLiveActivity: false, hasDemo: false) == [.chatAndInput])
    }

    @MainActor
    @Test("登入 Shell 全螢幕:開啟只記下主機、不動 path;關閉清掉")
    func loginShellIsFullScreenNotPushed() {
        let flow = SettingsFlow()
        let host = HostSelection.host(SettingsRouteTests.hostID)
        flow.path = [.host(host)]

        flow.openLoginShell(host)
        #expect(flow.loginShell == host)
        #expect(flow.path == [.host(host)])

        flow.closeLoginShell()
        #expect(flow.loginShell == nil)
        #expect(flow.path == [.host(host)])
    }

    @MainActor
    @Test("登入 Shell 開著時主機被移除:全螢幕一併關閉;範例主機不受影響")
    func loginShellClosesWhenHostRemoved() {
        let flow = SettingsFlow()
        flow.openLoginShell(.host(SettingsRouteTests.hostID))
        flow.pruneMissingHosts(existing: [])
        #expect(flow.loginShell == nil)
        let demo = SettingsFlow()
        demo.openLoginShell(.demo)
        demo.pruneMissingHosts(existing: [])
        #expect(demo.loginShell == .demo)
    }

    @Test("通知只有主機頁一個入口:沒有一般通知頁,主機頁的列尾顯示開或關")
    func notificationsOnlyFromHost() throws {
        #expect(!(try SourceScan.file("SettingsRoute.swift")).contains("generalNotifications"))
        #expect(!(try SourceScan.file("GeneralSettingsPages.swift")).contains("GeneralNotificationsPage"))
        #expect(try SourceScan.file("HostAgentPages.swift").contains("HostNotificationsStatus"))
    }

    @Test("主機頁通知列尾的狀態:沒登入是需要登入,開著是開,其餘是關")
    func notificationsRowStatus() {
        #expect(HostNotificationsStatus.resolve(isOn: true, needsSignIn: true) == .signInRequired)
        #expect(HostNotificationsStatus.resolve(isOn: true, needsSignIn: false) == .on)
        #expect(HostNotificationsStatus.resolve(isOn: false, needsSignIn: false) == .off)
        #expect(HostNotificationsStatus.resolve(isOn: nil, needsSignIn: false) == .off)
    }

    @Test("外觀與 App 鎖是設定根頁的就地控制項,不再推頁")
    func appearanceAndAppLockInline() throws {
        let tab = try SourceScan.file("SettingsTab.swift")
        #expect(tab.contains("AppearanceInlineRow"))
        #expect(tab.contains("AppLockInlineRow"))
        let route = try SourceScan.file("SettingsRoute.swift")
        #expect(!route.contains("generalAppearance"))
        #expect(!route.contains("case appLock"))
    }

    @Test("登入方式與已登入裝置併成一頁")
    func signInAndDevicesMerged() throws {
        let member = try SourceScan.file("MemberView.swift")
        #expect(member.contains("struct SignInAndDevicesView"))
        #expect(!member.contains("struct SignInMethodsView"))
        #expect(!member.contains("struct SignInDevicesView"))
        #expect(!(try SourceScan.file("SettingsRoute.swift")).contains("case signInMethods"))
    }

    @Test("登入 Shell 用全螢幕呈現")
    func loginShellUsesFullScreenCover() throws {
        #expect(try SourceScan.file("SettingsTab.swift").contains("fullScreenCover"))
    }
    @Test("分享與配對引導是 sheet,不是設定堆疊上的頁")
    func shareAndPairingAreSheets() throws {
        let route = try SourceScan.file("SettingsRoute.swift")
        #expect(!route.contains("case share"))
        #expect(!route.contains("case pairGuide"))
        let tab = try SourceScan.file("SettingsTab.swift")
        #expect(tab.contains("hostTaskSheets"))
        #expect(!tab.contains(".pairGuide"))
        #expect(try SourceScan.file("HostOverviewView.swift").contains("flow.openShare"))
    }

    @Test("外部導覽先收起 sheet 與全螢幕:設定的各個深層連結入口與離開設定 tab 都呼叫 closeModals")
    func externalNavigationClosesModals() throws {
        let tab = try SourceScan.file("SettingsTab.swift")
        let calls = tab.count("closeModals")
        #expect(calls >= 8, "openPending* 七個入口加上離開設定 tab 都要收起 sheet,實際 \(calls)")
        #expect(tab.contains("isSelected"))
    }
}
