import Foundation
import Observation
import PurrdrCore

/// 主機頁「Agent」區的 model(#477、#1486):每種 Agent 一列(頭像、名稱、一句狀態、啟用開關)。
/// **啟用 Agent** 就是同意(ADR-0002、ADR-0020 補遺):開關送主機的「啟用／停用」(purrdr.host#378),主機把該 Agent 需要的設定全部裝好或撤掉,
/// 不再逐項詢問、沒有確認對話框;畫面直接用回覆的狀態。同時仍更新這支手機「啟用哪些 Agent」(決定新增聊天的選單與用量區,不同步)。
/// 唯讀裝置與主機服務沒宣告能力(太舊)時只改這支手機的選擇、不送。
@MainActor
@Observable
public final class HostAgentSettingsModel {
    public enum Detection: Equatable, Sendable {
        /// 還在偵測。
        case checking
        case detected
        case notDetected
        /// 偵測失敗(主機離線):不標示,不影響開關。
        case unknown
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public var agent: AgentID
        public var name: String
        public var isEnabled: Bool
        public var detection: Detection
        /// 主機回報的啟用狀態(還沒讀到、太舊或沒有連線時是 `nil`)。
        public var activation: AgentActivation?
        public var id: AgentID { agent }

        public init(agent: AgentID, name: String, isEnabled: Bool, detection: Detection, activation: AgentActivation? = nil) {
            self.agent = agent
            self.name = name
            self.isEnabled = isEnabled
            self.detection = detection
            self.activation = activation
        }
    }

    private var storedEnabled: Set<AgentID>
    /// 啟用中的 Agent:有名冊時永遠讀名冊的當下值(聊天自動重新啟用、別處改了,這頁立刻一致),沒有才用自己存的。
    public private(set) var enabled: Set<AgentID> {
        get { current?() ?? storedEnabled }
        set { storedEnabled = newValue }
    }
    private var detection: [AgentID: Detection] = [:]
    private var activations: [AgentID: AgentActivation] = [:]
    /// 啟用或停用的請求沒送到主機的 Agent。
    private var requestFailed: Set<AgentID> = []
    /// 沒送到的請求是啟用(true)還是停用(false);「再試一次」重送同一個。
    private var failedIntent: [AgentID: Bool] = [:]
    private(set) var support: AgentRowStatus.HostSupport = .unknown

    private let detect: @MainActor () async throws -> Set<AgentID>
    private let save: @MainActor (Set<AgentID>) -> Void
    /// 名冊目前的啟用值;偵測後補寫入的設定在切換開關前先讀進來。
    private let current: (@MainActor () -> Set<AgentID>)?
    /// 主機的啟用登記;沒有主機服務連線時是 `nil`(只改本機)。
    private let activation: (any AgentActivationManaging)?
    /// 主機服務有沒有宣告 `agent_activation`;`nil` 是不知道(連不上)。
    private let advertises: @MainActor () async -> Bool?
    private let isReadOnly: @MainActor () -> Bool
    /// 主機回了認不得的項目、狀態或原因碼時記診斷(只記類別)。
    private let reportUnknown: @MainActor (Set<InterpretationKind>) -> Void
    /// 最近一次送往主機的請求(測試等它做完)。
    private(set) var pending: Task<Void, Never>?

    public init(
        enabled: Set<AgentID>, detect: @escaping @MainActor () async throws -> Set<AgentID>, save: @escaping @MainActor (Set<AgentID>) -> Void,
        current: (@MainActor () -> Set<AgentID>)? = nil, activation: (any AgentActivationManaging)? = nil,
        advertises: @escaping @MainActor () async -> Bool? = { nil }, isReadOnly: @escaping @MainActor () -> Bool = { false },
        reportUnknown: @escaping @MainActor (Set<InterpretationKind>) -> Void = { _ in }
    ) {
        storedEnabled = enabled
        self.detect = detect
        self.save = save
        self.current = current
        self.activation = activation
        self.advertises = advertises
        self.isReadOnly = isReadOnly
        self.reportUnknown = reportUnknown
    }

    public var rows: [Row] {
        HostAgentSettings.configurable.map { agent in
            Row(
                agent: agent, name: Self.name(of: agent), isEnabled: enabled.contains(agent), detection: detection[agent] ?? .checking,
                activation: activations[agent])
        }
    }

    public func row(for agent: AgentID) -> Row? {
        rows.first { $0.agent == agent }
    }

    /// 這一列的一句狀態。
    func statusLine(for agent: AgentID) -> AgentRowStatus {
        guard let row = row(for: agent) else { return .none }
        return .resolve(
            .init(
                isEnabled: row.isEnabled, detection: row.detection, activation: row.activation, support: support,
                requestFailed: requestFailed.contains(agent)))
    }

    /// 被鎖住時的原因種類(只用來挑白話說明);沒有被鎖住的項目是 `nil`。
    func lockedReason(for agent: AgentID) -> AgentActivationReason? {
        guard enabled.contains(agent), let item = activations[agent]?.firstItem(.locked) else { return nil }
        return AgentActivationReason(code: item.reason, state: .locked)
    }

    /// 設定失敗的項目裡有 herdr 整合(只有這種才給可拷貝到主機的指令)。
    func failedIntegration(for agent: AgentID) -> Bool {
        activations[agent]?.items.contains { $0.state == .failed && $0.kind == .agentIntegration } ?? false
    }

    /// 啟用中的 Agent 名稱(主機頁列的副標);全關是空陣列。
    public var enabledNames: [String] { Self.enabledNames(of: enabled) }

    /// 啟用中的 Agent 名稱(順序同新增聊天);主機頁的列不開子頁 model 時也用這個。
    public static func enabledNames(of enabled: Set<AgentID>) -> [String] {
        HostAgentSettings.configurable.filter(enabled.contains).map(name(of:))
    }

    /// 這支裝置能不能把開關送到主機:有連線、沒有唯讀、主機服務有宣告能力。
    private var canSendToHost: Bool { activation != nil && support == .supported && !isReadOnly() }

    public func setEnabled(_ agent: AgentID, _ isEnabled: Bool) {
        var updated = enabled
        guard HostAgentSettings.configurable.contains(agent), updated.contains(agent) != isEnabled else { return }
        if isEnabled { updated.insert(agent) } else { updated.remove(agent) }
        enabled = updated
        save(updated)
        requestFailed.remove(agent)
        failedIntent[agent] = nil
        guard canSendToHost else { return }
        send(agent, enable: isEnabled)
    }

    /// 「再試一次」:重送沒送到的那個請求(預設是啟用;主機只補沒裝好的項目)。唯讀、太舊時不做事;
    /// 停用失敗時本機已關,重送的是停用。
    public func retry(_ agent: AgentID) {
        let intent = failedIntent[agent] ?? true
        guard canSendToHost, !intent || enabled.contains(agent) else { return }
        requestFailed.remove(agent)
        failedIntent[agent] = nil
        send(agent, enable: intent)
    }

    /// 畫面出現:偵測一次、讀主機的啟用狀態,逐列標示。
    public func load() async {
        let found = try? await detect()
        for agent in HostAgentSettings.configurable {
            guard let found else {
                detection[agent] = .unknown
                continue
            }
            detection[agent] = found.contains(agent) ? .detected : .notDetected
        }
        await refreshActivation()
    }

    private func refreshActivation() async {
        guard let activation else { return }
        switch await advertises() {
        case .some(true): support = .supported
        case .some(false):
            support = .outdated
            return
        case .none: return
        }
        // 讀失敗(連不上)就沿用上次的值。
        guard let latest = try? await activation.agentActivations() else { return }
        merge(latest)
    }

    /// 測試用:等已送出的請求做完。
    func settle() async { await pending?.value }

    private func send(_ agent: AgentID, enable: Bool) {
        guard let activation else { return }
        let previous = pending
        pending = Task { [weak self] in
            await previous?.value
            do {
                let latest = enable ? try await activation.enableAgent(agent) : try await activation.disableAgent(agent)
                self?.merge(latest)
            } catch HostServiceError.hostServiceUpdateRequired {
                self?.support = .outdated
            } catch {
                self?.requestFailed.insert(agent)
                self?.failedIntent[agent] = enable
            }
        }
    }

    /// 套用主機回的狀態。`restart_required` 只在啟用的回覆為真,之後讀狀態不保留:沿用我們已記下、仍啟用中的旗標,停用就清掉。
    private func merge(_ latest: [AgentActivation]) {
        let unknown = UnknownInterpretation.kinds(in: latest)
        if !unknown.isEmpty { reportUnknown(unknown) }
        for var entry in latest {
            if entry.isEnabled, activations[entry.agent]?.restartRequired == true { entry.restartRequired = true }
            if !entry.isEnabled { entry.restartRequired = false }
            activations[entry.agent] = entry
        }
    }

    static func name(of agent: AgentID) -> String {
        AgentCatalog.profile(for: agent).presentation.displayName ?? agent.canonicalName
    }
}
