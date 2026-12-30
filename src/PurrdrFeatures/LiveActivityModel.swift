import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrNotificationContent

/// 即時動態的控制器(正式是 app 的 ActivityKit 實作;ActivityKit 只在 app 與 Widget extension,package 看不到它)。
@MainActor
public protocol LiveActivityControlling: AnyObject {
    /// 開始或更新那一張即時動態;`staleDate` 是顯示中最早到期的時間。
    /// 回傳套用後那張還在不在(`.notRunning`:系統不允許或 `request` 失敗)。
    func apply(_ content: LiveActivityContentState, staleDate: Date?) async -> LiveActivityApplyResult
    /// 結束即時動態(立即從鎖定畫面移除)。
    func end() async
    /// 拿到新的活動權杖(hex;活動結束是 `nil`)時呼叫。
    var onToken: (@MainActor (String?) -> Void)? { get set }
    /// 系統設定有沒有允許即時動態(使用者可在 iPhone 設定關掉)。
    var areActivitiesEnabled: Bool { get }
    /// 目前有沒有一張還在的即時動態(被滑掉或結束的不算)。
    var hasLiveActivity: Bool { get }
    /// 手上那張被使用者滑掉或系統結束時呼叫;只通知,**不會自動重開**。
    var onActivityEnded: (@MainActor () -> Void)? { get set }
}

/// 設定裡「即時動態」列顯示的狀態(#987)。
public enum LiveActivityStatus: Equatable, Sendable {
    /// 鎖定畫面上有一張。
    case showing
    /// 內容有,但使用者滑掉了(或系統結束了);不會自動重開。
    case closed
    /// 系統設定沒有允許即時動態。
    case systemDisabled
    /// 目前沒有需要顯示的 Agent。
    case noContent
    /// 沒有登入帳號(即時動態只在登入時使用)。
    case signedOut
    /// 按了「重新顯示」但系統沒開成。
    case failed
}

/// 通知桌面小工具重新讀內容(正式是 `WidgetCenter.reloadAllTimelines()`)。
@MainActor
public protocol WidgetReloading: AnyObject {
    func reload()
}

/// 即時動態與小工具的一個 Agent:種類、狀態、主機名稱與使用者取的 Workspace、Tab 名稱(ADR-0032);沒有對話標題、預覽或任何對話內容(spec 故事 64)。
public struct LiveActivityAgent: Equatable, Sendable {
    public var paneID: String
    public var kind: String
    public var status: AgentStatus
    public var hostName: String?
    /// 推播配對雜湊;主機沒開通知時是 `local:<主機 id>`。
    public var pairing: String
    /// 使用者取的 Workspace 與 Tab 名稱;沒有是 `nil`。
    public var workspace: String?
    public var tab: String?

    public init(
        paneID: String, kind: String, status: AgentStatus, hostName: String?, pairing: String, workspace: String? = nil, tab: String? = nil
    ) {
        self.paneID = paneID
        self.kind = kind
        self.status = status
        self.hostName = hostName
        self.pairing = pairing
        self.workspace = workspace
        self.tab = tab
    }

    /// 從 Agent 列轉出;只取種類、狀態、主機與 Workspace、Tab 名稱。Demo 主機不顯示(回 `nil`)。
    public init?(row: AgentRow, hostName: String?, pairing: String?) {
        guard case .host(let id) = row.host else { return nil }
        self.init(
            paneID: row.paneID, kind: AgentID(herdrName: row.kind).canonicalName, status: row.activityStatus, hostName: hostName,
            pairing: pairing ?? LiveActivityRules.localPairing(hostID: id.uuidString),
            workspace: row.workspace.isEmpty ? nil : row.workspace, tab: row.tabName.isEmpty ? nil : row.tabName)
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
/// - 一張、最多 3 列、需要你優先、過期規則都在 `LiveActivityRules`(與後台相同)。
/// - 本機只在 app 開著時看得到列表;app 在背景時由後台推播更新同一張(活動權杖經 `activityTokenChanged` 交給推播對帳)。
/// - 登出:結束、清掉小工具內容、權杖交回 `nil`。
@MainActor
@Observable
public final class LiveActivityModel {
    @ObservationIgnored private let controller: any LiveActivityControlling
    @ObservationIgnored private let snapshot: any LiveActivitySnapshotSharing
    @ObservationIgnored private let widgets: any WidgetReloading
    @ObservationIgnored private let now: () -> Int
    @ObservationIgnored private let activityTokenChanged: @MainActor (String?) -> Void
    /// 使用者選的聊天(ADR-0032、#1228);`nil` 表示沒接(維持自動挑選)。
    public let selection: LiveActivitySelection?
    /// 設定裡「即時動態」列的狀態(#987);`refreshStatus()` 重算。
    public private(set) var status: LiveActivityStatus = .noContent
    /// 每個 Agent 目前狀態第一次被看到的時間(Unix 秒);狀態一變重新計時,過期從這裡算。
    @ObservationIgnored private var since: [String: (state: LiveActivityRowState, at: Int)] = [:]
    @ObservationIgnored private var lastContent: LiveActivityContentState?
    @ObservationIgnored private var isActivityRunning = false
    /// 已登出(`shutdown()` 之後到 `resume()` 之前)。
    public private(set) var isShutDown = false
    /// 使用者按「重新顯示」沒開成:說明留到下一次成功或再按(不被後續的重算悄悄蓋回「已關閉」)。
    @ObservationIgnored private var redisplayFailed = false
    /// 顯示中最早到期的時間:app 據此排程重新評估,不靠輪詢。
    public private(set) var nextEvaluation: Date?

    public init(
        controller: any LiveActivityControlling, snapshot: any LiveActivitySnapshotSharing, widgets: any WidgetReloading,
        now: @escaping () -> Int = { Int(Date().timeIntervalSince1970) },
        selection: LiveActivitySelection? = nil,
        activityTokenChanged: @escaping @MainActor (String?) -> Void
    ) {
        self.selection = selection
        self.controller = controller
        self.snapshot = snapshot
        self.widgets = widgets
        self.now = now
        self.activityTokenChanged = activityTokenChanged
        controller.onToken = { [weak self] token in self?.activityTokenChanged(token) }
        // 被滑掉或系統結束:只更新狀態,不重開(尊重使用者的關閉動作;內容真的變了才由 `update` 重開)。
        controller.onActivityEnded = { [weak self] in
            self?.isActivityRunning = false
            self?.refreshStatus()
        }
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
                updatedAt: since[key]?.at ?? time, workspace: agent.workspace, tab: agent.tab))
        }
        since = since.filter { seen.contains($0.key) }
        let content = LiveActivityRules.compose(rows, now: time)
        nextEvaluation = LiveActivityRules.nextExpiry(of: content).map { Date(timeIntervalSince1970: TimeInterval($0)) }
        defer { refreshStatus() }
        guard content != lastContent else { return }
        lastContent = content
        snapshot.save(content)
        widgets.reload()
        if content.isEmpty {
            if isActivityRunning {
                isActivityRunning = false
                await controller.end()
            }
        } else {
            // 控制器回報活動已不在(被滑掉、系統不允許、request 失敗)就不算執行中,之後全部結束時不必再 end。
            isActivityRunning = await controller.apply(content, staleDate: nextEvaluation) == .running
            if isActivityRunning { redisplayFailed = false }
        }
    }

    /// 登出(或刪除會員):結束即時動態、清掉小工具內容、通知小工具重載,活動權杖交回 `nil`。之後的更新被忽略,直到 `resume()`。
    public func shutdown() async {
        isShutDown = true
        since = [:]
        lastContent = nil
        nextEvaluation = nil
        isActivityRunning = false
        redisplayFailed = false
        await controller.end()
        snapshot.clear()
        widgets.reload()
        activityTokenChanged(nil)
        refreshStatus()
    }

    /// 重算設定列的狀態(畫面出現、回前景、活動結束、每次更新後)。
    public func refreshStatus() {
        let next: LiveActivityStatus
        if isShutDown {
            next = .signedOut
        } else if !controller.areActivitiesEnabled {
            next = .systemDisabled
        } else if controller.hasLiveActivity {
            redisplayFailed = false
            next = .showing
        } else if lastContent?.isEmpty ?? true {
            redisplayFailed = false
            next = .noContent
        } else {
            next = redisplayFailed ? .failed : .closed
        }
        // 值有變才寫:@Observable 的寫入會通知畫面重畫。
        if status != next { status = next }
    }

    /// 「重新顯示」:略過內容去重,以目前內容再要一張(只在前景能開始)。沒有內容、登出、系統不允許時不開,狀態說明原因。
    public func redisplay() async {
        redisplayFailed = false
        refreshStatus()
        guard !isShutDown, controller.areActivitiesEnabled, let content = lastContent, !content.isEmpty else { return }
        isActivityRunning = await controller.apply(content, staleDate: nextEvaluation) == .running
        redisplayFailed = !isActivityRunning
        refreshStatus()
    }

    /// 重新登入後恢復。
    public func resume() {
        isShutDown = false
        refreshStatus()
    }
}

extension LiveActivityLink {
    /// 點即時動態或小工具的一列:走和點推播一樣的路由,開到那個 Agent 的聊天(「需要你」的核准卡在聊天底部)。
    public var pushRoute: PushRoute { PushRoute(keyHash: pairing, paneID: agentID) }
}
