import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrNotificationContent

/// 即時動態的控制器(正式是 app 的 ActivityKit 實作;ActivityKit 只在 app 與 Widget extension,package 看不到它)。
@MainActor
public protocol LiveActivityControlling: AnyObject {
    /// 開始或更新那一張即時動態;`staleDate` 是顯示中最早到期的時間。
    func apply(_ content: LiveActivityContentState, staleDate: Date?) async
    /// 結束即時動態(立即從鎖定畫面移除)。
    func end() async
    /// 目前有沒有一張還在的活動(只有 `.active`／`.stale` 算;被使用者滑掉或系統結束的不算,#988)。
    var hasActiveActivity: Bool { get }
    /// 系統設定現在允不允許開即時動態(`ActivityAuthorizationInfo().areActivitiesEnabled`)。
    var areActivitiesEnabled: Bool { get }
    /// 拿到新的活動權杖(hex;活動結束是 `nil`)時呼叫。
    var onToken: (@MainActor (String?) -> Void)? { get set }
}

/// 通知桌面小工具重新讀內容(正式是 `WidgetCenter.reloadAllTimelines()`)。
@MainActor
public protocol WidgetReloading: AnyObject {
    func reload()
}

/// 即時動態與小工具的一個 Agent:**只有狀態**,沒有標題、workspace、預覽或任何對話內容(spec 故事 64)。
public struct LiveActivityAgent: Equatable, Sendable {
    public var paneID: String
    public var kind: String
    public var status: AgentStatus
    public var hostName: String?
    /// 推播配對雜湊;主機沒開通知時是 `local:<主機 id>`。
    public var pairing: String

    public init(paneID: String, kind: String, status: AgentStatus, hostName: String?, pairing: String) {
        self.paneID = paneID
        self.kind = kind
        self.status = status
        self.hostName = hostName
        self.pairing = pairing
    }

    /// 從 Agent 列轉出;只取種類、狀態與主機。Demo 主機不顯示(回 `nil`)。
    public init?(row: AgentRow, hostName: String?, pairing: String?) {
        guard case .host(let id) = row.host else { return nil }
        self.init(
            paneID: row.paneID, kind: AgentID(herdrName: row.kind).canonicalName, status: row.status, hostName: hostName,
            pairing: pairing ?? LiveActivityRules.localPairing(hostID: id.uuidString))
    }

    var state: LiveActivityRowState? {
        switch status {
        case .working: .running
        case .blocked: .waiting
        case .done: .done
        case .idle, .unknown: nil
        }
    }
}

/// 即時動態與小工具的 model(#763):Agent 狀態進,一張內容出。
///
/// - 一張、最多 5 列、需要你優先、過期規則都在 `LiveActivityRules`(與後台相同)。
/// - 本機只在 app 開著時看得到列表;app 在背景時由後台推播更新同一張(活動權杖經 `activityTokenChanged` 交給推播對帳)。
/// - 登出:結束、清掉小工具內容、權杖交回 `nil`。
@MainActor
public final class LiveActivityModel {
    private let controller: any LiveActivityControlling
    private let snapshot: any LiveActivitySnapshotSharing
    private let widgets: any WidgetReloading
    private let now: () -> Int
    private let activityTokenChanged: @MainActor (String?) -> Void
    /// 每個 Agent 目前狀態第一次被看到的時間(Unix 秒);狀態一變重新計時,過期從這裡算。
    private var since: [String: (state: LiveActivityRowState, at: Int)] = [:]
    private var lastContent: LiveActivityContentState?
    private var isActivityRunning = false
    private var isShutDown = false
    /// 顯示中最早到期的時間:app 據此排程重新評估,不靠輪詢。
    public private(set) var nextEvaluation: Date?

    public init(
        controller: any LiveActivityControlling, snapshot: any LiveActivitySnapshotSharing, widgets: any WidgetReloading,
        now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) },
        activityTokenChanged: @escaping @MainActor (String?) -> Void
    ) {
        self.controller = controller
        self.snapshot = snapshot
        self.widgets = widgets
        self.now = now
        self.activityTokenChanged = activityTokenChanged
        controller.onToken = { [weak self] token in self?.activityTokenChanged(token) }
    }

    /// 目前所有 Agent 的狀態(列表有變、到期時間到、回到前景時呼叫)。
    public func update(_ agents: [LiveActivityAgent]) async {
        guard !isShutDown else { return }
        let time = now()
        var rows: [LiveActivityRow] = []
        var seen: Set<String> = []
        for agent in agents {
            guard let state = agent.state else { continue }
            let key = "\(agent.pairing)/\(agent.paneID)"
            seen.insert(key)
            if since[key]?.state != state { since[key] = (state, time) }
            rows.append(LiveActivityRow(
                id: agent.paneID, agent: agent.kind, state: state, host: agent.hostName, pairing: agent.pairing, approvalId: nil,
                updatedAt: since[key]?.at ?? time))
        }
        since = since.filter { seen.contains($0.key) }
        let content = LiveActivityRules.compose(rows, now: time)
        nextEvaluation = LiveActivityRules.nextExpiry(of: content).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        guard content != lastContent else { return }
        lastContent = content
        snapshot.save(content)
        widgets.reload()
        if content.isEmpty {
            if isActivityRunning {
                isActivityRunning = false
                await controller.end()
            }
        } else if !controller.hasActiveActivity && !controller.areActivitiesEnabled {
            // 活動已被滑掉或系統結束,而且系統設定不允許再開:不 request(控制器會記診斷)。
            isActivityRunning = false
        } else {
            // 活動被滑掉或結束後,內容有變才會走到這裡:`apply` 發現沒有活動就重新開一張(#988)。
            isActivityRunning = true
            await controller.apply(content, staleDate: nextEvaluation)
        }
    }

    /// 登出(或刪除會員):結束即時動態、清掉小工具內容、通知小工具重載,活動權杖交回 `nil`。之後的更新被忽略,直到 `resume()`。
    public func shutdown() async {
        isShutDown = true
        since = [:]
        lastContent = nil
        nextEvaluation = nil
        isActivityRunning = false
        await controller.end()
        snapshot.clear()
        widgets.reload()
        activityTokenChanged(nil)
    }

    /// 重新登入後恢復。
    public func resume() {
        isShutDown = false
    }
}

extension LiveActivityLink {
    /// 點即時動態或小工具的一列:走和點推播一樣的路由,開到那個 Agent 的聊天(「需要你」的核准卡在聊天底部)。
    public var pushRoute: PushRoute { PushRoute(keyHash: pairing, paneID: agentID) }
}
