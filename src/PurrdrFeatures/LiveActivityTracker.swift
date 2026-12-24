import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrNotificationContent

/// 跟著合併的 Agent 列表更新即時動態與小工具(#763)。
///
/// 只在 app 在前景時跑(`scenePhase == .active`,見 `RootTabs`):列表有變就重新算,
/// 顯示中最早到期的時間到了也重算(過期的列拿掉),不靠輪詢。背景時由後台推播更新同一張即時動態。
@MainActor
public final class LiveActivityTracker {
    private let merged: MergedAgentListModel
    private let model: LiveActivityModel
    /// 設定裡「即時動態」列用的 model(#987)。
    public var activityModel: LiveActivityModel { model }
    /// 主機 id → 推播配對雜湊(沒開通知的主機沒有)。
    private let pairings: @MainActor () -> [String: String]
    /// 目前還存在的主機 id(`HostSelection.storedValue`;含 Demo 模式的範例主機);已刪除的主機,選擇自動移除。`nil` 不修剪主機。
    /// 回 `nil`(主機清單還沒讀完)時不依主機修剪,免得冷啟動時清掉所有選擇。
    private let knownHosts: (@MainActor () -> Set<String>?)?
    /// 使用者選的清單有變(或回到前景重算)時,整份交給推播服務送後台(只含有推播配對的主機,ADR-0032);`nil` 不送。
    private let activityListChanged: (@MainActor ([PushActivityListItem]) -> Void)?

    public init(
        merged: MergedAgentListModel, model: LiveActivityModel, pairings: @escaping @MainActor () -> [String: String],
        knownHosts: (@MainActor () -> Set<String>?)? = nil, activityListChanged: (@MainActor ([PushActivityListItem]) -> Void)? = nil
    ) {
        self.merged = merged
        self.model = model
        self.pairings = pairings
        self.knownHosts = knownHosts
        self.activityListChanged = activityListChanged
    }

    /// 一個選擇對到的聊天:代表 Agent(Tab 裡第一個)與它的推播配對。
    package struct Resolved: Equatable {
        var hostID: String
        /// 推播配對雜湊;主機沒開通知時是 `local:<主機 id>`(後台不認得,不送清單)。
        var pairing: String
        var paneID: String
        var hasBackendPairing: Bool
    }

    /// 把使用者的選擇對回現有的 Tab(依選擇順序):找不到 Tab、Tab 沒有 Agent、Demo 主機的略過。
    package static func resolve(choices: [LiveActivityChoice], tabs: [SpacesTab], pairings: [String: String]) -> [Resolved] {
        choices.compactMap { choice in
            guard let tab = tabs.first(where: { $0.host.storedValue == choice.host && $0.key == choice.tab }),
                  let agent = tab.agent, case .host(let id) = tab.host else { return nil }
            let hostID = id.uuidString
            let pairing = pairings[hostID]
            return Resolved(
                hostID: hostID, pairing: pairing ?? LiveActivityRules.localPairing(hostID: hostID), paneID: agent.paneID,
                hasBackendPairing: pairing != nil)
        }
    }

    /// 只留使用者選的 Agent(沒選任何聊天就沒有卡片);自動挑選(舊後台)時全留。
    package static func filter(_ agents: [LiveActivityAgent], to resolved: [Resolved]) -> [LiveActivityAgent] {
        let wanted = Set(resolved.map { "\($0.pairing)/\($0.paneID)" })
        return agents.filter { wanted.contains("\($0.pairing)/\($0.paneID)") }
    }

    /// 送給後台的清單:只有開了通知(有推播配對)的主機;最多 3 筆、去重。
    package static func wireItems(from resolved: [Resolved]) -> [PushActivityListItem] {
        var items: [PushActivityListItem] = []
        for entry in resolved where entry.hasBackendPairing {
            let item = PushActivityListItem(pairing: entry.pairing, agentId: entry.paneID)
            if !items.contains(item) { items.append(item) }
        }
        return Array(items.prefix(LiveActivitySelection.limit))
    }

    /// 聊天關閉、主機刪除的自動移除(沒有快照的主機不動,免得暫時連不上就清掉選擇)。
    package func pruneSelection() {
        guard let selection = model.selection else { return }
        let tabs = merged.allTabs
        var liveTabs: [String: Set<String>] = [:]
        for host in Set(tabs.map(\.host.storedValue)) {
            liveTabs[host] = Set(tabs.filter { $0.host.storedValue == host }.map(\.key))
        }
        // 一個 Tab 都沒有的快照不算數:主機剛重啟或重連時快照可能暫時是空的,不能因此清掉所有選擇
        // (最後一個聊天關掉後,留下的選擇不顯示任何東西,主機再有聊天時才修剪)。
        let known = knownHosts?() ?? Set(selection.choices.map(\.host))
        selection.prune(knownHosts: known, liveTabs: liveTabs)
        selection.refreshTitles(Dictionary(tabs.map { ("\($0.host.storedValue)/\($0.key)", $0.title) }, uniquingKeysWith: { first, _ in first }))
    }

    /// 列轉成即時動態用的 Agent:只取種類、狀態、主機與使用者取的 Workspace、Tab 名稱(沒有對話標題、預覽)。Demo 主機的列略過。
    package static func agents(
        rows: [AgentRow], hostName: (HostSelection) -> String?, pairings: [String: String]
    ) -> [LiveActivityAgent] {
        rows.compactMap { row in
            // 沒有 Tab 的對話不支援即時動態(選擇綁「主機加 Tab」)。
            guard !row.isStandalone, case .host(let id) = row.host else { return nil }
            return LiveActivityAgent(row: row, hostName: hostName(row.host), pairing: pairings[id.uuidString])
        }
    }

    /// 讀目前要顯示的 Agent。**有副作用**:使用者選了清單時會先修剪選擇(`pruneSelection`)並通知後台清單變了(`activityListChanged`),
    /// 所以名字帶 `refresh`;放在 `withObservationTracking` 裡跑,讓 `merged` 與選擇的任何變動都再觸發一輪。
    private func refreshAndReadAgents() -> [LiveActivityAgent] {
        let pairings = pairings()
        let all = Self.agents(rows: merged.agentRows, hostName: { [merged] in merged.hostLabel(of: $0)?.name }, pairings: pairings)
        // 沒接選擇(舊測試與舊組合)或舊後台(沒有清單介面)時維持自動挑選。
        guard let selection = model.selection, !selection.usesAutomaticPicking else { return all }
        pruneSelection()
        // 沒開通知的主機後台不認得,選了也不顯示(不佔名額),所以不納入。
        let resolved = Self.resolve(choices: selection.activeChoices, tabs: merged.allTabs, pairings: pairings)
        // 登出後不再送清單(後台已清掉這支裝置的權杖與清單)。
        if !model.isShutDown { activityListChanged?(Self.wireItems(from: resolved)) }
        return Self.filter(all, to: resolved)
    }

    private var task: Task<Void, Never>?

    /// 整體進入前景才跑,背景不推進(#492);由 app 以整體 `scenePhase` 驅動。
    public func drive(isActive: Bool) {
        if isActive {
            guard task == nil else { return }
            task = Task { await run() }
        } else {
            task?.cancel()
            task = nil
        }
    }

    /// 前景時的更新迴圈;被取消(進背景、離開)就結束。
    public func run() async {
        let (changes, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        var iterator = changes.makeAsyncIterator()
        while !Task.isCancelled {
            let agents = withObservationTracking { refreshAndReadAgents() } onChange: { signal.yield() }
            await model.update(agents)
            let timer = model.nextEvaluation.map { date in
                Task {
                    // 被取消(下一輪開始前 `timer?.cancel()`)時 `sleep` 立刻丟錯;不能再 yield,
                    // 否則每一輪都會被上一輪取消的計時器喚醒，變成主執行緒上的無限重算(#923)。
                    do {
                        try await Task.sleep(for: .seconds(max(1, date.timeIntervalSinceNow)))
                    } catch {
                        return
                    }
                    signal.yield()
                }
            }
            _ = await iterator.next()
            timer?.cancel()
        }
    }
}
