import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 跨主機用量讀到的最後一份值:離開頁面再開、主機連不上時顯示上次的值(只在這次 app 執行期間)。
@MainActor
public final class CrossHostUsageCache {
    var readings: [String: HostUsageReading] = [:]

    public init() {}
}

/// 帳號與設定的「所有主機用量」頁的 model(ADR-0023):同一個帳號合併成一列、不同帳號各列。
@MainActor
@Observable
public final class CrossHostUsageModel {
    /// 讀一台主機一種 Agent 的用量;`manually` 是使用者下拉(一律查)。沒有資料回 `nil`。
    public typealias Reader = @Sendable (_ host: HostSelection, _ agent: AgentID, _ manually: Bool) async throws -> PlanUsage?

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

    public init(
        hosts: [HostOption], agents: [AgentID], hasSource: @escaping (HostSelection, AgentID) -> Bool, read: @escaping Reader,
        cache: CrossHostUsageCache = CrossHostUsageCache(), samples: [Sample] = []
    ) {}

    /// 有任何一台主機有用量來源(或有範例);沒有時入口與頁面都不出現。
    public var hasSource: Bool { false }

    /// 這個帳號出現在哪些主機(名稱)。
    public func hostNames(of account: AccountUsage) -> [String] { [] }

    /// 打開頁面:每個來源讀一次(主機服務自己節流)。
    public func load() async {}

    /// 下拉:每個帳號只挑一台已連線的主機查。
    public func refresh() async {}
}
