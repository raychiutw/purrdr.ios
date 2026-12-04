import Foundation
import Testing

/// 主機 tab 選單階層(#742,方案 B)的守門:舊入口(「這台主機的設定」「編輯主機」兩個並列入口、帳號頁的主機通知開關)已消失,
/// 通知只在主機首頁,帳號頁只剩帳號層級的「通知裝置」。
@Suite("主機選單階層用法")
struct HostMenuUsageTests {
    /// 已移除的畫面型別:任何檔案都不該再宣告或引用。
    static let removedTypes = [
        "HostPushSection", "HostSettingsPage", "HostAgentSettingsPage", "HostPairedDevicesPage",
        "AccountNotificationsView",
    ]

    @Test("舊的設定頁、編輯頁入口與帳號通知頁已消失")
    func oldEntriesAreGone() {
        for file in SourceScan.files(.features) {
            for name in Self.removedTypes {
                #expect(!file.contains(name), "\(file.name) 還有 \(name)")
            }
            #expect(!file.contains(#""Settings for This Host""#), "\(file.name) 還有「這台主機的設定」入口")
            #expect(!file.contains(#""Edit Host""#), "\(file.name) 還有「編輯主機」入口")
            #expect(!file.contains(#""hosts.settings""#), "\(file.name) 還有 hosts.settings 入口")
            #expect(!file.contains(#""hosts.edit""#), "\(file.name) 還有 hosts.edit 入口")
        }
    }

    @Test("帳號頁沒有主機通知(開關、種類、測試通知、通知子頁)")
    func accountHasNoHostNotifications() throws {
        for name in ["MemberView.swift", "PlusFeatures.swift", "PlusView.swift"] {
            let file = try SourceScan.file(name)
            for token in ["HostPushRow", "HostPushTestRow", "PushKindToggles", "HostPushKindsRow", "hostPushConfirmation", "notificationsLink"] {
                #expect(!file.contains(token), "\(name) 還有 \(token)")
            }
            #expect(!file.contains(#""account.notifications""#), "\(name) 還有帳號通知入口")
        }
    }

    @Test("帳號頁仍保留帳號層級的「通知裝置」")
    func accountKeepsNotificationDevices() throws {
        let member = try SourceScan.file("MemberView.swift")
        #expect(member.contains("NavigationLink(value: SettingsRoute.pushDevices)"))
        #expect(member.contains(#""member.pushDevices""#))
        #expect(try SourceScan.file("SettingsTab.swift").contains("PushDevicesView("), "通知裝置頁由設定的目的地建立(#852)")
    }

    @Test("主機首頁的通知:沒登入時是「需要登入帳號」並開帳號頁(主機同步已搬到帳號頁,#853)")
    func homeShowsSignInPrompt() throws {
        let sections = try SourceScan.file("HostHomeSections.swift")
        #expect(sections.contains("HostAccountRequirement.needsSignIn(.notifications"))
        #expect(!sections.contains("HostAccountRequirement.needsSignIn(.hostSync"))
        #expect(!sections.contains("HostSyncHomeSection"))
        #expect(sections.contains(#""hosts.notifications.signIn""#))
        #expect(!sections.contains(#""hosts.sync.signIn""#))
    }

    @Test("主機首頁沒有往第 3 階推的連結:只推進 SettingsRoute 或單層的用量擷取頁")
    func homeHasNoDeepLinks() throws {
        let overview = try SourceScan.file("HostOverviewView.swift")
        #expect(!overview.contains("SettingsRoute.notifications"))
        #expect(!overview.contains("SettingsRoute.agents"))
        #expect(!overview.contains("SettingsRoute.hostSettings"))
        #expect(!overview.contains("SettingsRoute.pairedDevices"))
    }
}
