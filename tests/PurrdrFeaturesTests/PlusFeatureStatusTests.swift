import Testing
@testable import PurrdrFeatures

/// Purrdr Plus 頁「你的 Plus 包含」功能列尾的目前狀態(#323)。
struct PlusFeatureStatusTests {
    @Test("通知列尾是開啟通知的主機數，沒有主機時是關閉")
    func notificationsValue() {
        #expect(PlusFeatureStatus(notifyingHostCount: 2, deviceCount: nil).value(for: .notifications) == "2 hosts")
        #expect(PlusFeatureStatus(notifyingHostCount: 0, deviceCount: nil).value(for: .notifications) == "Off")
    }

    @Test("通知裝置列尾是支數，還沒讀到清單時不顯示")
    func devicesValue() {
        #expect(PlusFeatureStatus(notifyingHostCount: 0, deviceCount: 2).value(for: .devices) == "2 devices")
        #expect(PlusFeatureStatus(notifyingHostCount: 0, deviceCount: nil).value(for: .devices) == nil)
    }
}

/// Plus 頁功能列要如實揭露「主機同步」(App Store 3.1.2),但它只是說明、不能操作;同步的開關只在主機首頁。
struct PlusHostSyncDisclosureTests {
    @Test("功能列包含主機同步,而且只是說明:不可點、沒有列尾狀態")
    func hostSyncIsInformationalRow() {
        #expect(PlusFeature.allCases.contains(.hostSync))
        #expect(!PlusFeature.hostSync.isInteractive)
        #expect(PlusFeatureStatus(notifyingHostCount: 1, deviceCount: 1).value(for: .hostSync) == nil)
        #expect(PlusFeature.devices.isInteractive)
    }

    @Test("未訂閱說明同步主機,已訂閱說明到主機分頁開啟")
    func hostSyncDetail() throws {
        let features = try SourceScan.file("PlusFeatures.swift")
        #expect(features.contains(#""Sync your hosts between your devices""#))
        #expect(features.contains(#""Sync your hosts between your devices. Turn it on in the Hosts tab.""#))
    }

    @Test("帳號頁與 Plus 頁沒有主機同步的入口或開關")
    func noSyncEntryOnAccountOrPlus() throws {
        for name in ["MemberView.swift", "PlusView.swift", "PlusFeatures.swift"] {
            let file = try SourceScan.file(name)
            for token in ["HostSyncRows", "HostSyncModel", "settings.hostSync", "account.locked.hostSync", "HostSyncHomeSection"] {
                #expect(!file.contains(token), "\(name) 還有 \(token)")
            }
        }
        let view = try SourceScan.file("PlusView.swift")
        #expect(view.contains("feature.isInteractive"), "只有 isInteractive 的功能列才能用 NavigationLink")
    }
}
