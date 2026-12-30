/// 一段對話還在跑的背景 Agent(`agent.background`,purrdr.ios#1722):主機只讀對話紀錄,不推送,要重新整理就再問一次。
public struct BackgroundAgentList: Sendable, Equatable {
    public struct Agent: Sendable, Equatable {
        /// 拿來停止這一個;沒有(分不出是哪一個,或它在等自己開的背景工作)就不能單獨停。
        public var agentID: String?
        /// 啟動時給的說明。
        public var name: String
        public var kind: String?

        public init(agentID: String? = nil, name: String, kind: String? = nil) {
            self.agentID = agentID
            self.name = name
            self.kind = kind
        }
    }

    /// 主機能不能只停這段對話的一個;`false` 時 `agents` 是空的,不代表沒有背景 Agent。
    public var canStopOne: Bool
    public var agents: [Agent]

    public init(canStopOne: Bool, agents: [Agent]) {
        self.canStopOne = canStopOne
        self.agents = agents
    }

    public init(_ wire: HostServiceProtocol.AgentBackgroundResult) {
        canStopOne = wire.canStopOne
        agents = wire.agents.map { Agent(agentID: $0.agentId, name: $0.name, kind: $0.kind) }
    }
}

extension BackgroundAgentList {
    /// 清單上的一列。主機的清單會重讀,列的識別不可跟著位置走。
    public struct Row: Identifiable, Sendable, Equatable {
        /// 有 `agent_id` 就用它;沒有的用說明與種類,同樣的再以第幾個分開。兩種不會互撞。
        public enum ID: Hashable, Sendable {
            case agent(String)
            case unidentified(name: String, kind: String?, occurrence: Int)
        }

        public var id: ID
        public var agent: Agent
    }

    public static func rows(of agents: [Agent]) -> [Row] {
        var seen: [Row.ID: Int] = [:]
        return agents.map { agent in
            if let agentID = agent.agentID { return Row(id: .agent(agentID), agent: agent) }
            let first = Row.ID.unidentified(name: agent.name, kind: agent.kind, occurrence: 0)
            let occurrence = seen[first, default: 0]
            seen[first] = occurrence + 1
            return Row(id: .unidentified(name: agent.name, kind: agent.kind, occurrence: occurrence), agent: agent)
        }
    }
}
