import Foundation
import PurrdrCore

/// 經主機服務查詢、安裝、還原 Agent 整合(`agent_integration.status`／`install`／`restore`;SSH 橋接與 HTTPS 共用)。
/// 主機服務沒宣告 `agent_integration`(太舊)時照實回報,不退回 SSH。還原只走 `agent_integration.restore`,不直接叫 herdr uninstall。
public struct HostServiceAgentIntegration: AgentIntegrationProviding {
    private let connection: HTTPSHostConnection

    public init(connection: HTTPSHostConnection) { self.connection = connection }

    public func status() async throws -> [AgentIntegrationEntry] {
        let reply = try await exchange { .agentIntegrationStatus(.init(requestId: $0)) }
        guard case .agentIntegrationStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.integrations.map(Self.entry(from:))
    }

    public func install(_ agent: AgentID) async throws -> AgentIntegrationInstallOutcome {
        guard AgentIntegrationCatalog.isInstallable(agent) else { throw AgentIntegrationError.unsupported }
        let name = agent.canonicalName
        let reply = try await exchange { .agentIntegrationInstall(.init(requestId: $0, agent: name)) }
        guard case .agentIntegrationInstallResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return AgentIntegrationInstallOutcome(entry: Self.entry(from: result.integration), restartRequired: result.restartRequired)
    }

    public func restore(_ agent: AgentID) async throws -> Bool {
        guard AgentIntegrationCatalog.isInstallable(agent) else { throw AgentIntegrationError.unsupported }
        let name = agent.canonicalName
        let reply = try await exchange { .agentIntegrationRestore(.init(requestId: $0, agent: name)) }
        guard case .agentIntegrationRestoreResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.restored
    }

    static func entry(from wire: HostServiceProtocol.AgentIntegration) -> AgentIntegrationEntry {
        let state: AgentIntegrationEntry.State = switch wire.state {
        case .current: .current
        case .outdated: .outdated
        case .notInstalled: .notInstalled
        case .unsupported: .unsupported
        case .unrecognized: .unknown
        }
        return AgentIntegrationEntry(agent: AgentID(herdrName: wire.agent), state: state, installedByPurrdr: wire.installedByPurrdr)
    }

    private func exchange(_ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage) async throws -> HostServiceProtocol.ServerMessage {
        let welcome = try await connection.hostServiceInfo()
        guard welcome.features?.contains("agent_integration") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.agentIntegration, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await connection.withDeadline(HostCommandDeadline.standard) { try await connection.sendKeepingErrors(make) }
        if case .errorMessage(let message) = reply { throw HTTPSHostConnection.error(for: message) }
        return reply
    }
}
