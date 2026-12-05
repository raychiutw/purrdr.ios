import Foundation
import PurrdrCore

extension HTTPSHostConnection: HostAgentDetecting {
    /// `agents.installed`:收到回應就代表連得上主機,一個都沒裝是空集合;連不上丟錯。主機服務不認得的 agent 名稱忽略。
    public func installedAgents() async throws -> Set<AgentID> {
        let reply = try await exchange(feature: "agents.installed") { .agentsInstalled(.init(requestId: $0)) }
        guard case .agentsInstalledResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        let detected = result.agents.filter(\.installed).map { AgentID(herdrName: $0.agent) }
        return Set(detected).intersection(HostAgentSettings.configurable)
    }
}
