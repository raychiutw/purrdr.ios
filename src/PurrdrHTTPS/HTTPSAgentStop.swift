import Foundation
import PurrdrCore

extension HTTPSHostConnection {
    public func backgroundAgents(paneID: String) async throws -> BackgroundAgentList {
        let welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
        guard HostServiceFeature.agentStopOne.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.agentStopOne, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await exchange(feature: "agent.background") { .agentBackground(.init(requestId: $0, paneId: paneID)) }
        guard case .agentBackgroundResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return BackgroundAgentList(result)
    }

    public func stopAgent(paneID: String, target: AgentStopTarget, expecting: SendExpectation) async throws -> AgentStopReport {
        // 撥號、握手就失敗:請求沒送出(`RequestNotSentError`),與送出後沒回覆分開。
        let session: HostServiceSession
        let welcome: HostServiceProtocol.Welcome
        do {
            welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
            session = try await withDeadline(HostCommandDeadline.standard) { try await self.liveSession() }
        } catch {
            throw RequestNotSentError(error)
        }
        // 只停一個要另一個能力;主機沒宣告就什麼都不送,不可以改成停全部。
        let agentID: String?
        let wireTarget: HostServiceProtocol.AgentStopTarget
        let feature: HostServiceFeature
        switch target {
        case .turn: (wireTarget, feature, agentID) = (.turn, .agentStop, nil)
        case .background: (wireTarget, feature, agentID) = (.background, .agentStop, nil)
        case .subagent(let id): (wireTarget, feature, agentID) = (.agent, .agentStopOne, id)
        }
        guard feature.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(feature, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await withDeadline(HostCommandDeadline.standard) {
            try await self.send(on: session) {
                .agentStop(.init(requestId: $0, paneId: paneID, target: wireTarget, agentId: agentID, expectedSession: expecting.session))
            }
        }
        guard case .agentStopResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return AgentStopReport(result)
    }
}
