import Foundation
import PurrdrCore

/// 新裝置核准(purrdr.host#205):已核准且非唯讀的裝置訂閱待核准的新裝置、核准或拒絕。
extension HTTPSHostConnection: DeviceApprovalHosting {
    /// 第一項是目前在等的請求,之後是推送的開啟與結束;串流中斷(連線結束)時以錯誤結束。呼叫端不再讀時關閉訂閱。
    public func subscribeToDeviceApprovals() async throws -> AsyncThrowingStream<DeviceApprovalUpdate, any Error> {
        let welcome = try await hostServiceInfo()
        guard HostServiceFeature.deviceApproval.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.deviceApproval, installedVersion: welcome.hostServiceVersion)
        }
        let session = try await liveSession()
        let streamID = await session.makeStreamID()
        let messages = await session.openStream(streamID)
        let pending: [HostServiceProtocol.DeviceApprovalRequest]
        do {
            let reply = try await withDeadline(HostCommandDeadline.standard) {
                try await self.send(on: session) { .deviceApprovalsSubscribe(.init(requestId: $0, streamId: streamID)) }
            }
            guard case .deviceApprovalsSubscribeResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
            pending = result.pending
        } catch {
            await session.closeStream(streamID)
            throw error
        }
        let (updates, continuation) = AsyncThrowingStream<DeviceApprovalUpdate, any Error>.makeStream()
        continuation.yield(.snapshot(pending.map(DeviceApprovalRequest.init)))
        let forwarding = Task {
            do {
                for try await message in messages {
                    switch message {
                    case .deviceApprovalOpened(let opened):
                        continuation.yield(.opened(DeviceApprovalRequest(opened.approval)))
                    case .deviceApprovalClosed(let closed):
                        continuation.yield(.closed(id: closed.approvalId, outcome: closed.outcome))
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
            Task { _ = await session.closeStream(streamID) }
        }
        return updates
    }

    /// 核准或拒絕。驗證碼不符丟 `DeviceApprovalError.codeMismatch`(請求仍在等);請求已結束丟 `.closed`;唯讀裝置丟 `HostServiceError.readOnlyDevice`;寫出後沒收到回覆丟 `HostRequestOutcomeUnknown`。
    public func answerDeviceApproval(
        id: String, approve: Bool, verificationCode: String?
    ) async throws -> HostServiceProtocol.DeviceApprovalStatus {
        let reply = try await sendConfirmingOutcomeKeepingErrors(deadline: HostCommandDeadline.standard) {
            .deviceApprovalAnswer(.init(requestId: $0, approvalId: id, approve: approve, verificationCode: approve ? verificationCode : nil))
        }
        switch reply {
        case .deviceApprovalAnswerResult(let result):
            return result.outcome
        case .errorMessage(let message):
            if message.code == .deviceApprovalClosed { throw DeviceApprovalError.closed }
            if message.code == .deviceApprovalCodeMismatch { throw DeviceApprovalError.codeMismatch }
            throw Self.error(for: message)
        default:
            throw HostServiceError.unexpectedResponse
        }
    }
}
