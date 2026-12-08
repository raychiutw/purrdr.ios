import Foundation
import Testing
@testable import PurrdrFeatures

/// 設定動線 P5(#1149、ADR-0030):每個層級沒有兩個同名標題、通知裝置單一入口、Plus 單一路徑、一般通知與主機頁同一個判斷。
@Suite("設定的命名與重複入口")
struct SettingsNamingTests {
    private static func raw(_ name: String) throws -> String {
        try String(contentsOf: SourceScan.Target.features.folder.appending(path: name), encoding: .utf8)
    }

    /// 檔案裡字面的 `.navigationTitle("…")`(同一頁重複寫同一標題只算一個)。
    private static func titles(in name: String) throws -> [String] {
        let text = try raw(name)
        let regex = try Regex(#"navigationTitle\("([^"\\]+)"\)"#)
        var seen: [String] = []
        for match in text.matches(of: regex) {
            if let title = match.output[1].substring.map(String.init), !seen.contains(title) { seen.append(title) }
        }
        return seen
    }

    @Test("設定 tab 的每一頁標題彼此不同:主機層級的通知與外觀加「主機」前綴,不與一般設定同名(D3)")
    func settingsPageTitlesAreUnique() throws {
        var all: [String] = []
        for file in ["SettingsTab.swift", "GeneralSettingsPages.swift", "PushDevicesSection.swift", "PlusView.swift"] {
            all += try Self.titles(in: file)
        }
        let duplicates = Dictionary(grouping: all, by: { $0 }).filter { $1.count > 1 }.keys.sorted()
        #expect(duplicates.isEmpty, "同名標題:\(duplicates)")
        #expect(all.contains("Host Notifications") && all.contains("Notifications"))
        #expect(all.contains("Host Appearance") && all.contains("Appearance"))
    }

    @Test("頁內的列不與頁標題同名:支援頁裡是「Contact Support」")
    func rowsDoNotRepeatPageTitle() throws {
        let text = try Self.raw("GeneralSettingsPages.swift")
        #expect(!text.contains(#"Button("Support""#))
        #expect(text.contains(#"Button("Contact Support""#))
        let host = try Self.raw("HostAgentPages.swift") + (try Self.raw("HostHomeSections.swift"))
        #expect(host.contains(#"HostRowLabel(title: "Host Notifications")"#))
        #expect(host.contains(#"HostRowLabel(title: "Host Appearance")"#))
    }

    @Test("通知裝置只有帳號頁一個入口:一般通知與 Plus 頁都沒有(D1)")
    func pushDevicesOnlyFromAccount() throws {
        for name in ["GeneralSettingsPages.swift", "PlusView.swift", "PlusFeatures.swift", "TopNavigationView.swift"] {
            let text = try Self.raw(name)
            #expect(!text.contains("SettingsRoute.pushDevices"), "\(name) 還有通知裝置入口")
            #expect(!text.contains("PushDevicesView"), "\(name) 還有通知裝置頁")
        }
        #expect(try Self.raw("MemberView.swift").contains("SettingsRoute.pushDevices"))
        // 帳號頁區塊標題不再與列同名。
        let member = try Self.raw("MemberView.swift")
        #expect(!member.contains(#"Text("Notification Devices")"#))
    }

    @Test("Purrdr Plus 只有設定 tab 的 .plus 路由一種呈現,sheet 版本已刪(D2、ADR-0030)")
    func plusHasSinglePresentation() throws {
        let navigation = try Self.raw("TopNavigationModel.swift")
        #expect(!navigation.contains("sheet = .plus"))
        #expect(navigation.contains("openPlus()"))
        #expect(!(try Self.raw("TopNavigationView.swift")).contains("PlusSheet"))
        #expect(!(try Self.raw("PlusView.swift")).contains("struct PlusSheet"))
        #expect(!(try Self.raw("PlusFeatures.swift")).contains("PlusFeatureDestination"))
    }

    @Test("一般通知與主機詳細頁用同一個判斷:連不上設定的狀態都不列(W5)")
    func generalNotificationsMatchHostHome() {
        let reachable: [HostOverview.Status] = [.connecting, .online, .readOnly]
        for status in reachable {
            #expect(HostHomeLayout.listsInNotifications(status))
        }
        let blocked: [HostOverview.Status] = [.demo, .needsPairing, .needsReconfirmation, .herdrTooOld(version: "0.9.0")]
        for status in blocked {
            #expect(!HostHomeLayout.listsInNotifications(status))
        }
        #expect(!HostHomeLayout.listsInNotifications(nil))
    }
}
