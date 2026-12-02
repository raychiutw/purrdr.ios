import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 主機名冊(#759):已存主機的清單、圖示與名稱、Agent 設定;成員與畫面直接向它查,不經 `HostsModel`。
@MainActor
@Observable
package final class HostRoster {
    /// 已存主機(依名稱排序)。
    package private(set) var hosts: [HostConfiguration] = [] {
        // 主機清單變了就重讀圖示(新增、同步來的主機可能已有存過的圖示)。
        didSet {
            icons = Dictionary(hosts.map { ($0.id, hostIcons.icon(for: $0.id) ?? .default) }, uniquingKeysWith: { first, _ in first })
        }
    }
    /// 已存主機的圖示;是 observable 狀態,改了圖示依賴它的畫面重新計算。
    package private(set) var icons: [UUID: HostIcon] = [:]

    let store: any HostStore
    @ObservationIgnored private let hostIcons: any HostIconStore
    @ObservationIgnored private let companions: [DemoCompanionHost]

    package init(store: any HostStore, hostIcons: any HostIconStore, companions: [DemoCompanionHost]) {
        self.store = store
        self.hostIcons = hostIcons
        self.companions = companions
    }

    /// 讀儲存裡的主機並依名稱排序(不套用)。
    func sortedHosts() throws -> [HostConfiguration] {
        try store.loadHosts().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 重讀儲存並套用。
    package func reload() throws {
        hosts = try sortedHosts()
    }

    /// 以讀好的清單取代名冊(冷啟動背景讀、同步與合併後)。
    func replace(_ newHosts: [HostConfiguration]) {
        hosts = newHosts
    }

    /// 就地修改某台已存主機的欄位(例如偵測到的作業系統)。
    func update(_ id: UUID, _ change: (inout HostConfiguration) -> Void) {
        guard let index = hosts.firstIndex(where: { $0.id == id }) else { return }
        change(&hosts[index])
    }

    package func configuration(for id: UUID) -> HostConfiguration? {
        hosts.first { $0.id == id }
    }

    /// 這個 id 是不是已存主機(`hostSettings`、`agentSettings` 只給已存主機)。
    package func isSaved(_ id: UUID) -> Bool {
        hosts.contains { $0.id == id }
    }

    func companion(_ id: UUID) -> DemoCompanionHost? {
        companions.first { $0.id == id }
    }

    /// 主機的顯示名稱(Demo 主機是「Demo」)。
    package func name(of host: HostSelection) -> String {
        switch host {
        case .demo: String(localized: "Demo")
        case .host(let id): configuration(for: id)?.name ?? companion(id)?.name ?? ""
        }
    }

    /// 已存主機的圖示;沒選過是預設圖示。
    package func icon(for id: UUID) -> HostIcon {
        icons[id] ?? .default
    }

    /// 列表上主機的圖示:示範主機用它自己的。
    func icon(of host: HostSelection) -> HostIcon {
        guard case .host(let id) = host else { return .default }
        return companion(id)?.icon ?? icon(for: id)
    }

    /// 存圖示;回傳是不是改了已存主機的圖示(呼叫端據此記成修改)。
    @discardableResult
    package func setIcon(_ icon: HostIcon, for id: UUID) -> Bool {
        let changed = icons[id] != icon && isSaved(id)
        hostIcons.setIcon(icon, for: id)
        icons[id] = icon
        return changed
    }

    /// 這台主機啟用的 Agent(`HostAgentSettings`):還沒設定過的主機沿用升級前的行為;範例主機全開。
    package func enabledAgents(on host: HostSelection) -> Set<AgentID> {
        switch host {
        case .demo: Set(HostAgentSettings.configurable)
        case .host(let id): HostAgentSettings.effective(configuration(for: id)?.enabledAgents)
        }
    }

    /// 存這台主機啟用的 Agent。只存在這支裝置:不算主機的修改(不同步),也不重建連線。
    package func setEnabledAgents(_ agents: Set<AgentID>, for id: UUID) {
        guard var host = configuration(for: id), host.enabledAgents != agents else { return }
        host.enabledAgents = agents
        guard (try? store.save(host)) != nil else { return }
        hosts = (try? sortedHosts()) ?? hosts
    }
}
