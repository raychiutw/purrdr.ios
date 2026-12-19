import Foundation
import PurrdrCore

/// 啟用 Agent(`agent_activation.*`,purrdr.host#378):SSH 橋接與 HTTPS 共用。
/// 主機服務沒宣告 `agent_activation`(太舊)時不送出、丟 `hostServiceUpdateRequired`,不退回 SSH。
extension HTTPSHostConnection: AgentActivationManaging {
    public func agentActivations() async throws -> [AgentActivation] {
        let reply = try await sendActivation { .agentActivationStatus(.init(requestId: $0)) }
        guard case .agentActivationStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.activations(result.agents)
    }

    public func enableAgent(_ agent: AgentID) async throws -> [AgentActivation] {
        let name = agent.canonicalName
        let reply = try await sendActivation { .agentActivationEnable(.init(requestId: $0, agent: name)) }
        guard case .agentActivationEnableResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.activations(result.agents)
    }

    public func disableAgent(_ agent: AgentID) async throws -> [AgentActivation] {
        let name = agent.canonicalName
        let reply = try await sendActivation { .agentActivationDisable(.init(requestId: $0, agent: name)) }
        guard case .agentActivationDisableResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.activations(result.agents)
    }

    public func registerAgents(_ agents: [AgentID]) async throws -> [AgentActivation] {
        let names = agents.map(\.canonicalName)
        let reply = try await sendActivation { .agentActivationRegister(.init(requestId: $0, agents: names)) }
        guard case .agentActivationRegisterResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.activations(result.agents)
    }

    /// 整段(含撥號、握手與能力檢查)都在期限內;能力沒宣告就不送。
    private func sendActivation(
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await withinDeadline(HostCommandDeadline.standard) { connection in
            let welcome = try await connection.hostServiceInfo()
            guard HostServiceFeature.agentActivation.isAdvertised(in: welcome.features) else {
                throw HostServiceError.hostServiceUpdateRequired(.agentActivation, installedVersion: welcome.hostServiceVersion)
            }
            return try await connection.sendKeepingErrors(make)
        }
        if case .errorMessage(let message) = reply { throw HTTPSHostConnection.error(for: message) }
        return reply
    }

    static func activations(_ wire: [HostServiceProtocol.AgentActivation]) -> [AgentActivation] {
        wire.map { entry in
            AgentActivation(
                agent: AgentID(herdrName: entry.agent), isEnabled: entry.enabled, deviceCount: entry.deviceCount,
                items: entry.items.map(item(from:)), restartRequired: entry.restartRequired)
        }
    }

    /// 不認得的項目(協定之後會增加)留成 `.unknown`,由上層記診斷。
    private static func item(from wire: HostServiceProtocol.AgentActivationItem) -> AgentActivation.Item {
        let kind = AgentActivation.Item.Kind(name: wire.item)
        let state: AgentActivation.Item.State = switch wire.state {
        case .installed: .installed
        case .notInstalled: .notInstalled
        case .installing: .installing
        case .failed: .failed
        case .locked: .locked
        case .notApplicable: .notApplicable
        case .unrecognized: .unrecognized
        }
        return AgentActivation.Item(kind: kind, state: state, reason: wire.reason, message: wire.message)
    }
}
