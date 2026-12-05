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
public struct AccountUsage: Equatable, Sendable, Identifiable {
    public var agent: AgentID
    public var account: PlanUsage.Account?
    public var usage: PlanUsage
    /// 這個帳號出現在哪些主機。
    public var hostIDs: [String]
    /// 顯示的是上次的值:來源主機連不上,或查詢失敗。
    public var isLastKnown: Bool

    /// 同一個帳號固定同一個 id;沒有 email 的以主機區分。
    public var id: String {
        let identity = account?.email?.lowercased() ?? hostIDs.joined(separator: ",")
        return "\(agent)|\(identity)|\(account?.workspace ?? "")"
    }
}

/// 帳號與設定的跨主機用量:同一個帳號只列一次,不同帳號各列、不加總。
public enum CrossHostUsage {
    /// 以 Agent、email、工作區認同一個帳號合併,取 `capturedAt` 較新的值;沒有 email 不合併。
    public static func merge(_ readings: [HostUsageReading]) -> [AccountUsage] {
        var groups: [[HostUsageReading]] = []
        for reading in readings {
            if let index = groups.firstIndex(where: { isSameAccount($0[0], reading) }) {
                groups[index].append(reading)
            } else {
                groups.append([reading])
            }
        }
        return groups.map { group in
            let newest = group.reduce(group[0]) { $1.usage.capturedAt > $0.usage.capturedAt ? $1 : $0 }
            return AccountUsage(
                agent: newest.agent, account: newest.usage.account, usage: newest.usage, hostIDs: group.map(\.hostID),
                isLastKnown: newest.usage.isStale || !newest.isConnected)
        }
    }

    private static func isSameAccount(_ first: HostUsageReading, _ second: HostUsageReading) -> Bool {
        guard first.agent == second.agent, let firstAccount = first.usage.account, let secondAccount = second.usage.account else { return false }
        return firstAccount.isSameAccount(as: secondAccount)
    }

    /// 下拉重新整理時要查的(主機、Agent):每個帳號只挑一台已連線的主機;沒有 email 的各自查。
    public static func refreshTargets(_ readings: [HostUsageReading]) -> [(hostID: String, agent: AgentID)] {
        var targets: [(hostID: String, agent: AgentID)] = []
        var seenAccounts: [HostUsageReading] = []
        for reading in readings where reading.isConnected {
            if reading.usage.account?.email != nil {
                if seenAccounts.contains(where: { isSameAccount($0, reading) }) { continue }
                seenAccounts.append(reading)
            }
            targets.append((reading.hostID, reading.agent))
        }
        return targets
    }

    /// 預設縮寫的 email:只留第一個字與網域。
    public static func maskedEmail(_ email: String) -> String {
        guard let at = email.lastIndex(of: "@"), let first = email.first, at > email.startIndex else { return "•••" }
        return "\(first)•••\(email[at...])"
    }
}
