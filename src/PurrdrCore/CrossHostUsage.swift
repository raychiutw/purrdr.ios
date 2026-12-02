import Foundation

/// 一台主機上一種 Agent 的用量讀取結果(有快取就是上次的值)。
public struct HostUsageReading: Equatable, Sendable {
    public var hostID: String
    public var agent: AgentID
    public var usage: PlanUsage
    /// 這台主機現在連得上。
    public var isConnected: Bool

    public init(hostID: String, agent: AgentID, usage: PlanUsage, isConnected: Bool) {
        self.hostID = hostID
        self.agent = agent
        self.usage = usage
        self.isConnected = isConnected
    }
}

/// 跨主機合併後的一個帳號的用量(ADR-0023)。
public struct AccountUsage: Equatable, Sendable {
    public var agent: AgentID
    public var account: PlanUsage.Account?
    public var usage: PlanUsage
    /// 這個帳號出現在哪些主機。
    public var hostIDs: [String]
    /// 顯示的是上次的值:來源主機連不上,或查詢失敗。
    public var isLastKnown: Bool
}

/// 帳號與設定的跨主機用量:同一個帳號只列一次,不同帳號各列、不加總。
public enum CrossHostUsage {
    /// 以 Agent、email、工作區認同一個帳號合併,取 `capturedAt` 較新的值;沒有 email 不合併。
    public static func merge(_ readings: [HostUsageReading]) -> [AccountUsage] {
        []
    }

    /// 下拉重新整理時要查的(主機、Agent):每個帳號只挑一台已連線的主機;沒有 email 的各自查。
    public static func refreshTargets(_ readings: [HostUsageReading]) -> [(hostID: String, agent: AgentID)] {
        []
    }

    /// 預設縮寫的 email:只留第一個字與網域。
    public static func maskedEmail(_ email: String) -> String {
        email
    }
}
