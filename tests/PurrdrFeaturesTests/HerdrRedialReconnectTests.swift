import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// herdr 好了之後會重新握手一次(#1580),整條連線斷開重建:進行中的訂閱要接回、卡片不能消失。
@MainActor
@Suite("herdr 好了重撥:訂閱接回")
struct HerdrRedialReconnectTests {
    private final class State: Sendable {
        let value = Mutex<HostServiceProtocol.HerdrReadiness>(.notRunning)
    }

    private static func service(state: State) -> InMemoryHostService {
        let pending = HostServiceProtocol.DeviceApprovalRequest(
            approvalId: "a1", deviceName: "New iPhone", readOnly: false, requestedAt: "2026-12-23T00:00:00Z", expiresAt: "2026-12-23T00:05:00Z")
        let service = InMemoryHostService(features: ["herdr_setup", "device_approval"]) { message in
            switch message {
            case .deviceApprovalsSubscribe(let request):
                return [.deviceApprovalsSubscribeResult(.init(requestId: request.requestId, streamId: request.streamId, pending: [pending]))]
            case .eventsSubscribe(let request):
                return [.eventsSubscribeResult(.init(requestId: request.requestId, streamId: request.streamId))]
            case .agentsList(let request):
                let current = state.value.withLock { $0 }
                guard current == .ready else {
                    return [.errorMessage(.init(requestId: request.requestId, code: .herdrUnavailable, message: "no herdr", herdrState: current))]
                }
                return [.agentsListResult(.init(requestId: request.requestId, snapshot: HostSnapshot(version: "0.9.5", workspaces: [], agents: [])))]
            default:
                return InMemoryHostService.rejectsUnhandled(message)
            }
        }
        service.setHerdrState(.notRunning)
        return service
    }

    @Test("核准請求的訂閱斷掉後重新訂閱,提示一直都在")
    func approvalsResubscribeAndKeepCards() async throws {
        let state = State()
        let service = Self.service(state: state)
        let connection = service.connection()
        let approvals = DeviceApprovalsModel(host: connection)
        let sleeper = SteppingSleeper()
        let running = Task { await approvals.run(sleep: sleeper.sleep) }
        defer { running.cancel() }
        try #require(await pollUntil { approvals.pending.map(\.id) == ["a1"] })

        state.value.withLock { $0 = .ready }
        service.setHerdrState(.ready)
        _ = try await connection.readSnapshot()
        #expect(service.openCount == 2)

        try #require(await pollUntil { await sleeper.waiting == 1 })
        #expect(approvals.pending.map(\.id) == ["a1"], "斷線空檔卡片不消失")
        await sleeper.advance()

        try #require(await pollUntil { service.requests(of: "device_approvals.subscribe").count == 2 && approvals.isLive })
        #expect(approvals.pending.map(\.id) == ["a1"])
    }

    @Test("事件訂閱跟著結束,呼叫端(主機更新來源)照既有方式重訂")
    func eventSubscriptionEnds() async throws {
        let state = State()
        let service = Self.service(state: state)
        let connection = service.connection()
        _ = try await connection.hostServiceInfo()
        let events = try await connection.subscribeToEvents([.agentStatusChanged(paneID: "w1:p1")])
        let ended = Mutex(false)
        let reading = Task {
            do { for try await _ in events {} } catch {}
            ended.withLock { $0 = true }
        }
        defer { reading.cancel() }

        state.value.withLock { $0 = .ready }
        service.setHerdrState(.ready)
        _ = try await connection.readSnapshot()

        #expect(await pollUntil { ended.withLock { $0 } })
    }
}
