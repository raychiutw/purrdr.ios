import Foundation
import PurrdrCore

/// Agent 請求與手機核准(host#129):訂閱等待中的請求、回答權限。
extension HTTPSHostConnection: AgentRequestHosting {
    public func hostFeatures() async throws -> [String] {
        try await hostServiceInfo().features ?? []
    }

    /// 第一項是目前待答的清單,之後是推送的開啟與結束;串流中斷(連線結束)時以錯誤結束。呼叫端不再讀時關閉訂閱。
    public func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error> {
        let welcome = try await hostServiceInfo()
        guard welcome.features?.contains("agent_requests") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.agentRequests, installedVersion: welcome.hostServiceVersion)
        }
        let session = try await liveSession()
        let streamID = await session.makeStreamID()
        let kinds: [HostServiceProtocol.AgentRequestKind]? = welcome.features?.contains("agent_questions") == true ? [.permission, .question] : nil
        let messages = await session.openStream(streamID)
        let pending: [HostServiceProtocol.AgentRequest]
        do {
            let reply = try await withDeadline(HostCommandDeadline.standard) {
                try await self.send(on: session) { .agentRequestsSubscribe(.init(requestId: $0, streamId: streamID, kinds: kinds)) }
            }
            guard case .agentRequestsSubscribeResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
            pending = result.pending
        } catch {
            await session.closeStream(streamID)
            throw error
        }
        let (updates, continuation) = AsyncThrowingStream<AgentRequestUpdate, any Error>.makeStream()
        continuation.yield(.snapshot(pending))
        let forwarding = Task {
            do {
                for try await message in messages {
                    switch message {
                    case .agentRequestOpened(let opened):
                        continuation.yield(.opened(opened.agentRequest))
                    case .agentRequestClosed(let closed):
                        continuation.yield(.closed(id: closed.agentRequestId, outcome: closed.outcome))
                    default:
                        continue
                    }
                }
                continuation.finish()
            } catch {
                self.noteEnding(error, of: session)
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in
            forwarding.cancel()
            Task { await self.unsubscribeAgentRequests(streamID, on: session) }
        }
        return updates
    }

    /// 回答權限請求。請求已結束(別處先答、逾時)丟 `AgentRequestError.gone`;唯讀裝置丟 `HostServiceError.readOnlyDevice`。
    public func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws -> PermissionAnswerReceipt {
        let decision: HostServiceProtocol.PermissionDecision
        let optionIndex: Int?
        let reason: String?
        switch choice {
        case .allowOnce:
            (decision, optionIndex, reason) = (.allowOnce, nil, nil)
        case .deny:
            (decision, optionIndex, reason) = (.deny, nil, nil)
        case .denyWithReason(let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            (decision, optionIndex, reason) = (.deny, nil, trimmed.isEmpty ? nil : trimmed)
        case .option(let index):
            (decision, optionIndex, reason) = (.claudeOption, index, nil)
        }
        let reply = try await withDeadline(HostCommandDeadline.standard) {
            try await self.sendKeepingErrors {
                .permissionAnswer(.init(requestId: $0, agentRequestId: agentRequestID, decision: decision, optionIndex: optionIndex, message: reason))
            }
        }
        switch reply {
        case .permissionAnswerResult:
            // message_delivered 隨第二次協定同步(purrdr.host#211)接上:現在的型別還沒有這個欄位。
            return PermissionAnswerReceipt()
        case .errorMessage(let message):
            if message.code == .agentRequestUnknown { throw AgentRequestError.gone }
            if message.code == .agentRequestTerminalOnly { throw AgentRequestError.terminalOnly }
            throw Self.error(for: message)
        default:
            throw HostServiceError.unexpectedResponse
        }
    }

    /// 回答提問。請求已結束丟 `AgentRequestError.gone`;唯讀裝置丟 `HostServiceError.readOnlyDevice`。
    public func answerQuestion(
        agentRequestID: String, action: HostServiceProtocol.QuestionAction,
        answers: [HostServiceProtocol.QuestionAnswerItem], note: String?
    ) async throws -> HostServiceProtocol.QuestionAnswerResult {
        let reply = try await withDeadline(HostCommandDeadline.standard) {
            try await self.sendKeepingErrors {
                .questionAnswer(.init(requestId: $0, agentRequestId: agentRequestID, action: action, answers: answers, note: note))
            }
        }
        switch reply {
        case .questionAnswerResult(let result):
            return result
        case .errorMessage(let message):
            if message.code == .agentRequestUnknown { throw AgentRequestError.gone }
            if message.code == .agentRequestTerminalOnly { throw AgentRequestError.terminalOnly }
            throw Self.error(for: message)
        default:
            throw HostServiceError.unexpectedResponse
        }
    }

    private func unsubscribeAgentRequests(_ streamID: String, on session: HostServiceSession) async {
        guard await session.closeStream(streamID) else { return }
        _ = try? await session.request { .agentRequestsUnsubscribe(.init(requestId: $0, streamId: streamID)) }
    }
}
