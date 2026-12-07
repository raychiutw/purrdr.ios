import Foundation
import Testing
@testable import PurrdrFeatures

/// 設定根頁的一般設定分類(#853、ADR-0025):通知、外觀、聊天與輸入、App 鎖、Demo 模式各一頁短頁,支援與關於在最下面。
@Suite("一般設定分類", .timeLimit(.minutes(1)))
struct GeneralSettingsTests {
    @Test("分類順序固定:通知、即時動態、外觀、聊天與輸入、App 鎖、Demo 模式")
    func categoryOrder() {
        #expect(
            GeneralSettingsCategory.categories(hasLiveActivity: true, hasAppLock: true, hasDemo: true)
                == [.notifications, .liveActivity, .appearance, .chatAndInput, .appLock, .demoMode])
    }

    @Test("沒有 App 鎖或 Demo 入口的版本不列那一類")
    func optionalCategoriesHidden() {
        #expect(GeneralSettingsCategory.categories(hasLiveActivity: true, hasAppLock: false, hasDemo: true) == [.notifications, .liveActivity, .appearance, .chatAndInput, .demoMode])
        #expect(GeneralSettingsCategory.categories(hasLiveActivity: true, hasAppLock: true, hasDemo: false) == [.notifications, .liveActivity, .appearance, .chatAndInput, .appLock])
        #expect(GeneralSettingsCategory.categories(hasLiveActivity: true, hasAppLock: false, hasDemo: false) == [.notifications, .liveActivity, .appearance, .chatAndInput])
    }

    @Test("沒有即時動態 model(預覽、測試)時不列即時動態,不留空白頁")
    func liveActivityHiddenWithoutModel() {
        #expect(
            GeneralSettingsCategory.categories(hasLiveActivity: false, hasAppLock: true, hasDemo: true)
                == [.notifications, .appearance, .chatAndInput, .appLock, .demoMode])
    }

    @Test("每一類推入對應的路由,標題等於那一列的文字")
    func routes() {
        let expected: [(GeneralSettingsCategory, SettingsRoute, String)] = [
            (.notifications, .generalNotifications, "Notifications"),
            (.liveActivity, .liveActivity, "Live Activity"),
            (.appearance, .generalAppearance, "Appearance"),
            (.chatAndInput, .chatAndInput, "Chat and Input"),
            (.appLock, .appLock, "App Lock"),
            (.demoMode, .demoMode, "Demo Mode"),
        ]
        for (category, route, title) in expected {
            #expect(category.route == route)
            #expect(route.title == .text(title))
        }
    }

    @Test("列的識別碼各自獨立,不和子頁內的列撞名")
    func identifiersAreUnique() {
        let all = GeneralSettingsCategory.categories(hasLiveActivity: true, hasAppLock: true, hasDemo: true)
        let identifiers = all.map(\.identifier) + ["settings.nav.support", "settings.nav.about"]
        #expect(Set(identifiers).count == identifiers.count)
        #expect(all.allSatisfy { $0.identifier.hasPrefix("settings.nav.") })
    }
}

/// 一般設定拆分的原始碼守門(#853):帳號頁不再夾帶 App 設定,各類各自一頁,設定值的存取不變。
@Suite("一般設定拆分守門", .timeLimit(.minutes(1)))
struct GeneralSettingsSplitUsageTests {
    @Test("帳號頁、登入選擇頁與骨架都沒有 App 設定段落")
    func accountHasNoAppSettings() throws {
        for name in ["MemberView.swift", "AccountEntryViews.swift", "SkeletonView.swift"] {
            let file = try SourceScan.file(name)
            #expect(!file.contains("SettingsSections"), "\(name) 還有 SettingsSections")
            #expect(!file.contains("AccountSettings"), "\(name) 還有 AccountSettings")
        }
        #expect(!(try SourceScan.file("SettingsView.swift")).contains("struct SettingsSections"))
    }

    @Test("設定根頁:一般設定與支援、關於都是 NavigationLink,沒有主機也看得到")
    func rootListsGeneralCategories() throws {
        let tab = try SourceScan.file("SettingsTab.swift")
        #expect(tab.contains("GeneralSettingsCategory.categories"))
        #expect(tab.contains("NavigationLink(value: SettingsRoute.support)"))
        #expect(tab.contains("NavigationLink(value: SettingsRoute.about)"))
        #expect(tab.contains(#""settings.nav.support""#))
        #expect(tab.contains(#""settings.nav.about""#))
        #expect(!tab.contains("private var content"), "沒有主機時根頁仍要有帳號卡與一般設定,不另用空狀態頁取代")
    }

    @Test("各頁都註冊在設定的導覽堆疊")
    func destinationsRegistered() throws {
        let tab = try SourceScan.file("SettingsTab.swift")
        for route in [
            "case .generalNotifications:", "case .liveActivity:", "case .generalAppearance:", "case .chatAndInput:", "case .appLock:", "case .demoMode:",
            "case .support:", "case .about:",
        ] {
            #expect(tab.contains(route), "設定的導覽目的地少了 \(route)")
        }
    }

    @Test("通知頁:每台主機一列推入那台主機的通知子頁,通知裝置捷徑切到帳號頁路徑")
    func notificationsOverview() throws {
        let page = try SourceScan.file("GeneralSettingsPages.swift")
        #expect(page.contains("SettingsRoute.notifications("))
        #expect(page.contains("flow.openPushDevices()"))
        let routes = try SourceScan.file("SettingsRoute.swift")
        #expect(routes.contains("func openPushDevices()"))
    }

    @Test("設定值仍綁同一個 SettingsModel(偏好的 UserDefaults 不變)")
    func settingsStayOnSettingsModel() throws {
        let page = try SourceScan.file("GeneralSettingsPages.swift")
        for binding in [
            "$model.appearance", "$model.planUsageDisplay", "$model.returnSends", "$model.hapticsEnabled", "$model.undoSendSeconds",
        ] {
            #expect(page.contains(binding), "少了 \(binding)")
        }
    }
}
