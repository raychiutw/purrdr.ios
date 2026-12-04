import Foundation
import Testing

/// 沒登入流程往右推入的原始碼守門(#623、spec #612;帳號搬進設定 tab 後不再是 modal,#852):
/// 選擇頁的列由系統 `NavigationLink` 推入、
/// 沒登入流程用系統返回(不自畫「<」)、底部固定區用 `safeAreaBar`(不自鋪 `.bar` 底)。
@Suite("帳號沒登入流程的推入頁")
struct AccountFullScreenUsageTests {
    @Test("選擇頁的列是 NavigationLink,列尾 > 由系統給")
    func chooseRowsAreNavigationLinks() throws {
        let entry = try SourceScan.file("AccountEntryViews.swift")
        #expect(entry.contains("NavigationLink(value: value)"))
        #expect(!entry.contains(#""chevron.right""#), "> 由 NavigationLink 給,不自己畫")
        #expect(!entry.contains(".pressableRow*"), "可點的列用系統按壓回饋")
    }

    @Test("沒登入流程用系統返回鈕,不自畫「<」,也不原地換內容")
    func entryFlowUsesSystemBack() throws {
        let member = try SourceScan.file("MemberView.swift")
        #expect(!member.contains(#""chevron.backward""#), "返回交給系統")
        #expect(!member.contains(#""member.entry.back""#))
        let entry = try SourceScan.file("AccountEntryViews.swift")
        #expect(entry.contains("NavigationStack(path: $pages)"))
        #expect(entry.contains(".navigationDestination(for: AccountEntryFlow.Page.self)"))
        #expect(!entry.contains("switch entry.screen"), "各頁由推入的 destination 決定,不看 entry.screen 原地換")
    }

    @Test("登入的對話框掛在 NavigationStack 外層,不掛在會被推入頁蓋住的根頁")
    func entryAlertsLiveOutsideTheStack() throws {
        let entry = try SourceScan.file("AccountEntryViews.swift")
        #expect(entry.contains(#".alert("No Member Found""#), "查無會員的對話框要在 AccountEntryStack")
        #expect(entry.contains("presenting: model.notice"), "帳號通知對話框要在 AccountEntryStack")
        let member = try SourceScan.file("MemberView.swift")
        #expect(!member.contains(#".alert("No Member Found""#), "根頁推入登入頁後看不到,不能掛在根頁")
    }

    @Test("底部固定區用 safeAreaBar,不自鋪 .bar 底")
    func bottomBarsUseSafeAreaBar() throws {
        let entry = try SourceScan.file("AccountEntryViews.swift")
        #expect(!entry.contains(".background(.bar)"))
        #expect(!entry.contains("safeAreaInset(edge: .bottom)"))
        #expect(entry.contains("safeAreaBar(edge: .bottom)"))
    }

    @Test("通知列的配對入口是系統按鈕,不用手勢加 trait;這支裝置的標示不自畫膠囊")
    func notificationRowsUseSystemControls() throws {
        let push = try SourceScan.file("HostPushSection.swift")
        #expect(!push.contains("*TapGesture*"), "配對入口用 Button")
        #expect(!push.contains(".accessibilityAddTraits(.isButton)"))
        let devices = try SourceScan.file("PushDevicesSection.swift")
        #expect(devices.contains("LabeledContent"))
        #expect(!devices.contains("background(.quaternary, in: Capsule())"))
    }
}
