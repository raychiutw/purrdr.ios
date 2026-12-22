import Foundation
import PurrdrCore

extension HTTPSHostConnection {
    public func stopAgent(paneID: String, target: AgentStopTarget, expecting: SendExpectation) async throws -> AgentStopReport {
        let welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
        guard HostServiceFeature.agentStop.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.agentStop, installedVersion: welcome.hostServiceVersion)
        }
        let wireTarget: HostServiceProtocol.AgentStopTarget = switch target {
        case .turn: .turn
        case .background: .background
        }
        let reply = try await exchange(feature: "agent.stop") {
            .agentStop(.init(requestId: $0, paneId: paneID, target: wireTarget, expectedSession: expecting.session))
        }
        guard case .agentStopResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return AgentStopReport(result)
    }
}
