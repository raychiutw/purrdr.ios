import Foundation
import Testing
@testable import PurrdrFeatures

/// 設定根頁的一般設定分類(#853、ADR-0025、#1266):即時動態、Demo 模式各一頁短頁,外觀與 App 鎖就地,支援與關於在最下面。
@Suite("一般設定分類", .timeLimit(.minutes(1)))
struct GeneralSettingsTests {
    @Test("分類順序固定:即時動態、Demo 模式(通知只在主機頁,外觀與 App 鎖是根頁就地控制項,#1266)")
    func categoryOrder() {
        #expect(GeneralSettingsCategory.categories(hasLiveActivity: true, hasDemo: true) == [.liveActivity, .demoMode])
    }

    @Test("中繼服務一類在即時動態之後、Demo 模式之前;沒有中繼服務 model 的版本不列")
    func relayServicesCategory() {
        #expect(
            GeneralSettingsCategory.categories(hasLiveActivity: true, hasDemo: true, hasRelayServices: true)
                == [.liveActivity, .relayServices, .demoMode])
        #expect(GeneralSettingsCategory.categories(hasLiveActivity: true, hasDemo: true, hasRelayServices: false).contains(.relayServices) == false)
    }

    @Test("沒有 Demo 入口或即時動態 model 的版本不列那一類,不留空白頁")
    func optionalCategoriesHidden() {
        #expect(GeneralSettingsCategory.categories(hasLiveActivity: true, hasDemo: false) == [.liveActivity])
        #expect(GeneralSettingsCategory.categories(hasLiveActivity: false, hasDemo: true) == [.demoMode])
    }

    @Test("每一類推入對應的路由")
    func routes() {
        let expected: [(GeneralSettingsCategory, SettingsRoute)] = [
            (.liveActivity, .liveActivity),
            (.relayServices, .relayServices),
            (.demoMode, .demoMode),
        ]
        for (category, route) in expected {
            #expect(category.route == route)
        }
    }

    @Test("列的識別碼各自獨立,不和子頁內的列撞名")
    func identifiersAreUnique() {
        let all = GeneralSettingsCategory.categories(hasLiveActivity: true, hasDemo: true, hasRelayServices: true)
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
            "case .liveActivity:", "case .demoMode:",
            "case .support:", "case .about:",
        ] {
            #expect(tab.contains(route), "設定的導覽目的地少了 \(route)")
        }
    }

    @Test("設定值仍綁同一個 SettingsModel(偏好的 UserDefaults 不變)")
    func settingsStayOnSettingsModel() throws {
        let page = try SourceScan.file("GeneralSettingsPages.swift")
        #expect(page.contains("$model.appearance"), "少了 $model.appearance")
        #expect(!page.contains("ChatAndInputSettingsPage"), "聊天與輸入頁已拔除")
        for removed in ["$model.returnSends", "$model.hapticsEnabled", "$model.undoSendSeconds"] {
            #expect(!page.contains(removed), "設定頁不該再綁 \(removed)")
        }
    }
}
