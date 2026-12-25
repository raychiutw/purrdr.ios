import PurrdrCore
import PurrdrTestSupport
import Testing

@Suite("假的主機連線:對事件串流動作")
struct FakeHostConnectionSubscriptionTests {
    @Test("訂閱還沒建立就要求結束:等訂閱出現再結束,不越界")
    func finishWaitsForSubscription() async throws {
        let connection = FakeHostConnection()
        await connection.expectSubscription()
        await connection.hold("events.subscribe")
        let subscribing = Task { try await connection.subscribeToEvents([]) }
        try await waitUntil { await !connection.requests.isEmpty }

        let finishing = Task { try await connection.finish(subscription: 0, throwing: HostServiceError.unreachable) }
        await connection.releaseHeld()

        let events = try await subscribing.value
        try await finishing.value
        await #expect(throws: HostServiceError.unreachable) { for try await _ in events {} }
    }
}
