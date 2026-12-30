import Foundation
import Observation
import PurrdrCore

/// 背景子 Agent 清單與只停一個要用到聊天 model 的哪些東西(#1722)。
@MainActor
package protocol BackgroundSubagentsHost: AnyObject {
    /// 有 herdr Pane 才列得出背景子 Agent。
    var hasHerdrPane: Bool { get }
    /// 這個聊天有停止功能,而且有 herdr Pane(唯讀裝置看得到清單、不能停)。
    var offersSubagentStop: Bool { get }
    var hasAgent: Bool { get }
    var agentStatus: AgentStatus? { get }
    var isReadOnly: Bool { get }
    var isOffline: Bool { get }
    /// 停主回合或停全部正在進行。
    var isStopping: Bool { get }
    /// 主機有沒有宣告能只停一個;`nil` 是現在讀不到。
    func advertisesSubagentStop() async -> Bool?
    func backgroundAgentList() async throws -> BackgroundAgentList
    func stopSubagent(agentID: String, session: String?) async -> SubagentStopResult
}

/// 背景子 Agent 清單(`agent.background`)與只停一個(`agent.stop` 的 target `agent`)的狀態。
/// 清單只屬於取得它的那個 session;結果只照主機回報,不自動再送。期限在傳輸層,這裡沒有自己的。
@MainActor
@Observable
package final class BackgroundSubagents {
    @ObservationIgnored package weak var host: (any BackgroundSubagentsHost)?

    package init() {}

    /// `nil` = 還沒讀、清單沒開,或主機沒有這項能力(照畫面清單,只能停止全部)。
    package private(set) var reading: BackgroundAgentsReading?
    package private(set) var request: SubagentStopRequest?
    package private(set) var stop: SubagentStop?
    /// 停某一個的請求還在路上(到主機回覆或逾時);期間停止全部與強制結束都不能送。
    package private(set) var isStopping = false
    private var capabilities = AdvertisedCapabilities()

    /// 清單開著:換 session 與停止之後重讀。
    @ObservationIgnored private var showsList = false
    /// 每次開始讀或丟掉清單就加一:較舊的回應回來時丟掉。
    @ObservationIgnored private var epoch = 0
    /// 聊天目前的 session;清單屬於它,停某一個時送的就是它。
    @ObservationIgnored private var session: String?

    /// 主機宣告過能只停一個(讀不到時保留上次知道的)。
    package var hostStopsOne: Bool { capabilities[.agentStopOne] == true }

    /// 主機能只停一個時的清單:整份以主機給的為準,不與畫面清單用名稱對起來。
    package var stoppableAgents: [BackgroundAgentList.Agent]? {
        guard case .loaded(let list)? = reading, list.canStopOne else { return nil }
        return list.agents
    }

    /// 清單看得到、但現在不能停的原因。
    package var lock: SubagentStopLock? {
        guard let host else { return nil }
        if host.isReadOnly { return .readOnly }
        if host.isOffline { return .offline }
        if host.isStopping { return .stoppingAll }
        // 「需要你」的 agent 永不中斷(F6.7)。
        return host.agentStatus == .blocked ? .needsAnswer : nil
    }

    /// 現在可以停某一個:沒有停止原因,也沒有另一個停止在路上。
    package var canStop: Bool { host?.offersSubagentStop == true && lock == nil && !isStopping }

    /// 聊天現在的 session;換了就丟掉舊清單與上一次的結果,回傳 `true`。
    /// 確認還開著就說明對話已換、不送;那句說明留到使用者收掉。
    package func noteSession(_ current: String?) -> Bool {
        guard current != session else { return false }
        session = current
        reading = nil
        epoch += 1
        if let request {
            stop = SubagentStop(request: request, result: .init(outcome: .conversationChanged))
            self.request = nil
        } else if stop?.outcome != .conversationChanged {
            stop = nil
        }
        return true
    }

    /// 每輪讀一次能力。
    package func refreshCapability() async {
        note(advertised: await host?.advertisesSubagentStop())
    }

    private func note(advertised: Bool?) {
        let merged = capabilities.merging([.agentStopOne: advertised])
        if merged != capabilities { capabilities = merged }
    }

    package func open() async {
        showsList = true
        await read()
    }

    package func close() {
        showsList = false
        epoch += 1
        if reading == .loading { reading = nil }
    }

    package func reloadIfShown() async {
        if showsList { await read() }
    }

    private func read() async {
        guard let host, host.hasHerdrPane, host.hasAgent else { return }
        epoch += 1
        let current = epoch
        let advertised = await host.advertisesSubagentStop()
        guard current == epoch else { return }
        note(advertised: advertised)
        guard capabilities[.agentStopOne] != false else {
            reading = nil
            return
        }
        if reading == nil || reading == .unreadable { reading = .loading }
        let loaded: BackgroundAgentsReading?
        do {
            loaded = .loaded(try await host.backgroundAgentList())
        } catch HostServiceError.hostServiceUpdateRequired, HostServiceError.unsupported {
            loaded = nil
        } catch {
            loaded = .unreadable
        }
        guard current == epoch else { return }
        reading = loaded
    }

    package func requestStop(_ agent: BackgroundAgentList.Agent) {
        guard canStop, let agentID = agent.agentID, stoppableAgents?.contains(agent) == true else { return }
        request = SubagentStopRequest(agentID: agentID, name: agent.name, session: session)
    }

    package func cancelStop() { request = nil }

    /// 確認停這一個:先同步取走確認再開 Task(#1002)。確認期間清單裡沒有它了就不送,不改停別的。
    package func acceptStop() -> Task<Void, Never>? {
        guard let request else { return nil }
        self.request = nil
        guard canStop else { return nil }
        guard let agents = stoppableAgents else {
            stop = SubagentStop(request: request, result: .init(outcome: .listUnavailable))
            return nil
        }
        guard agents.contains(where: { $0.agentID == request.agentID }) else {
            stop = SubagentStop(request: request, result: .init(outcome: .alreadyEnded))
            return nil
        }
        stop = SubagentStop(request: request)
        isStopping = true
        return Task { await perform(request) }
    }

    /// 收掉結果;停止中不收。
    package func dismiss() {
        if stop?.outcome != nil { stop = nil }
    }

    private func perform(_ request: SubagentStopRequest) async {
        let result = await host?.stopSubagent(agentID: request.agentID, session: request.session) ?? .init(outcome: .unconfirmed)
        isStopping = false
        // 途中換了對話就不寫。
        guard stop == SubagentStop(request: request) else { return }
        stop?.result = result
        await reloadIfShown()
    }
}

/// 背景子 Agent 清單的讀取(`agent.background`,#1722)。
public enum BackgroundAgentsReading: Sendable, Equatable {
    case loading
    case loaded(BackgroundAgentList)
    /// 讀不到清單:不可當成沒有。
    case unreadable
}

/// 等使用者確認要停的那一個背景子 Agent(#1722)。
public struct SubagentStopRequest: Sendable, Equatable {
    public var agentID: String
    public var name: String
    /// 使用者看到清單時的 session。
    public var session: String?
}

/// 一次「只停一個」的進度;`result` 為 `nil` 是停止中。
public struct SubagentStop: Sendable, Equatable {
    public var request: SubagentStopRequest
    public var result: SubagentStopResult?

    public var outcome: SubagentStopOutcome? { result?.outcome }
}

/// 清單看得到、但現在不能停的原因。
public enum SubagentStopLock: Sendable, Equatable {
    case readOnly, offline, needsAnswer, stoppingAll
}
