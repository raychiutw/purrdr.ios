import Foundation
import PurrdrCore

extension HTTPSHostConnection {
    public func stopAgent(paneID: String, target: AgentStopTarget, expecting: SendExpectation) async throws -> AgentStopReport {
        if case .subagent(let id) = target, let subagentStopper {
            return try await subagentStopper.stopSubagent(paneID: paneID, stopID: id, expectedSession: expecting.session)
        }
        // 撥號、握手就失敗:請求沒送出(`RequestNotSentError`),與送出後沒回覆分開。
        let session: HostServiceSession
        let welcome: HostServiceProtocol.Welcome
        do {
            welcome = try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceInfo() }
            session = try await withDeadline(HostCommandDeadline.standard) { try await self.liveSession() }
        } catch {
            throw RequestNotSentError(error)
        }
        guard HostServiceFeature.agentStop.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.agentStop, installedVersion: welcome.hostServiceVersion)
        }
        let wireTarget: HostServiceProtocol.AgentStopTarget = switch target {
        case .turn: .turn
        case .background: .background
        // 協定還沒有停一個(purrdr.host#549):什麼都不送,也不可以改成停全部。
        case .subagent: throw HostServiceError.hostServiceUpdateRequired(.agentStop, installedVersion: welcome.hostServiceVersion)
        }
        let reply = try await withDeadline(HostCommandDeadline.standard) {
            try await self.send(on: session) {
                .agentStop(.init(requestId: $0, paneId: paneID, target: wireTarget, expectedSession: expecting.session))
            }
        }
        guard case .agentStopResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return AgentStopReport(result)
    }
}
