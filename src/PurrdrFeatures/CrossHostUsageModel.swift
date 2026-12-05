import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 跨主機用量讀到的最後一份值:離開頁面再開、主機連不上時顯示上次的值(只在這次 app 執行期間)。
@MainActor
public final class CrossHostUsageCache {
    struct Key: Hashable {
        var hostID: String
        var agent: AgentID
    }

    var readings: [Key: HostUsageReading] = [:]

    public init() {}
}

/// 帳號與設定的「所有主機用量」頁的 model(ADR-0023):同一個帳號合併成一列、不同帳號各列。
@MainActor
@Observable
public final class CrossHostUsageModel {
    /// 讀一台主機一種 Agent 的用量;`manually` 是使用者下拉(一律查)。沒有資料回 `nil`。
    public typealias Reader = @MainActor (_ host: HostSelection, _ agent: AgentID, _ manually: Bool) async throws -> PlanUsage?

    /// Demo 的範例讀數:帶主機名稱,不經任何主機讀取。
    public struct Sample: Sendable {
        public var hostName: String
        public var reading: HostUsageReading

        public init(hostName: String, reading: HostUsageReading) {
            self.hostName = hostName
            self.reading = reading
        }
    }

    public private(set) var accounts: [AccountUsage] = []
    public private(set) var isLoading = false

    private let hosts: [HostOption]
    private let agents: [AgentID]
    private let sourceExists: (HostSelection, AgentID) -> Bool
    private let read: Reader
    private let cache: CrossHostUsageCache
    private let samples: [Sample]
    private let hostNamesByID: [String: String]

    public init(
        hosts: [HostOption], agents: [AgentID], hasSource: @escaping (HostSelection, AgentID) -> Bool, read: @escaping Reader,
        cache: CrossHostUsageCache = CrossHostUsageCache(), samples: [Sample] = []
    ) {
        self.hosts = hosts
        self.agents = agents
        sourceExists = hasSource
        self.read = read
        self.cache = cache
        self.samples = samples
        var names: [String: String] = [:]
        for host in hosts { names[host.id.storedValue] = host.name }
        for sample in samples { names[sample.reading.hostID] = sample.hostName }
        hostNamesByID = names
        rebuild()
    }

    /// 有任何一台主機有用量來源(或有範例);沒有時入口與頁面都不出現。
    public var hasSource: Bool { !samples.isEmpty || !targets.isEmpty }

    /// 這個帳號出現在哪些主機(名稱)。
    public func hostNames(of account: AccountUsage) -> [String] {
        account.hostIDs.compactMap { hostNamesByID[$0] }
    }

    /// 打開頁面:每個來源讀一次(主機服務自己節流)。
    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        for target in targets {
            await query(target, manually: false)
        }
        rebuild()
    }

    /// 下拉:每個帳號只挑一台已連線的主機查;還沒讀過與連不上的也查。
    public func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let known = targets.compactMap { cache.readings[$0.key] }
        let chosen = Set(CrossHostUsage.refreshTargets(known).map { CrossHostUsageCache.Key(hostID: $0.hostID, agent: $0.agent) })
        for target in targets {
            let cached = cache.readings[target.key]
            if cached == nil || cached?.isConnected == false || chosen.contains(target.key) {
                await query(target, manually: true)
            }
        }
        rebuild()
    }

    private struct Target {
        var host: HostOption
        var agent: AgentID

        var key: CrossHostUsageCache.Key { CrossHostUsageCache.Key(hostID: host.id.storedValue, agent: agent) }
    }

    /// 有來源的(主機、Agent),Agent 在前、主機依清單順序。
    private var targets: [Target] {
        agents.flatMap { agent in
            hosts.filter { sourceExists($0.id, agent) }.map { Target(host: $0, agent: agent) }
        }
    }

    private func query(_ target: Target, manually: Bool) async {
        do {
            if let usage = try await read(target.host.id, target.agent, manually) {
                cache.readings[target.key] = HostUsageReading(
                    hostID: target.key.hostID, agent: target.agent, usage: usage, isConnected: true)
            } else {
                cache.readings[target.key] = nil
            }
        } catch {
            if var lastKnown = cache.readings[target.key] {
                lastKnown.isConnected = false
                cache.readings[target.key] = lastKnown
            }
        }
    }

    private func rebuild() {
        accounts = CrossHostUsage.merge(targets.compactMap { cache.readings[$0.key] } + samples.map(\.reading))
    }
}

extension CrossHostUsageModel {
    /// Demo 的範例:同一個 Claude 帳號登入在兩台範例主機(合併成一列、取較新的值),另有一個 Codex 帳號。
    public static func demoSamples(now: Date) -> [Sample] {
        let resets = now.addingTimeInterval(2 * 60 * 60)
        func usage(email: String, workspace: String?, percent: Double, ageMinutes: Double) -> PlanUsage {
            PlanUsage(
                periods: [
                    .init(kind: .fiveHour, usedPercentage: percent, resetsAt: resets),
                    .init(kind: .week, usedPercentage: percent / 2, resetsAt: now.addingTimeInterval(3 * 24 * 60 * 60)),
                ],
                capturedAt: now.addingTimeInterval(-ageMinutes * 60), account: .init(email: email, workspace: workspace))
        }
        return [
            Sample(
                hostName: "Studio Mac",
                reading: HostUsageReading(
                    hostID: "demo-studio", agent: .claude, usage: usage(email: "demo@example.com", workspace: nil, percent: 62, ageMinutes: 8),
                    isConnected: true)),
            Sample(
                hostName: "Build Box",
                reading: HostUsageReading(
                    hostID: "demo-build-box", agent: .claude, usage: usage(email: "demo@example.com", workspace: nil, percent: 58, ageMinutes: 1),
                    isConnected: true)),
            Sample(
                hostName: "Studio Mac",
                reading: HostUsageReading(
                    hostID: "demo-studio", agent: .codex, usage: usage(email: "demo@example.com", workspace: "Demo Team", percent: 24, ageMinutes: 3),
                    isConnected: true)),
        ]
    }
}
