import Foundation
import PurrdrCore

/// Agent 請求與手機核准(host#129):訂閱等待中的請求、回答權限。
extension HTTPSHostConnection: AgentRequestHosting {
    public func hostFeatures() async throws -> [String] { [] }

    public func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error> {
        AsyncThrowingStream { $0.finish() }
    }

    public func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws {}
}
