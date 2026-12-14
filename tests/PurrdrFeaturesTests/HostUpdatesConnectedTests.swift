import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// `HostUpdates.onConnected`(#1347):每次連線建立(從連線中或失敗轉為已連線)呼叫一次;已連線期間的快照不再呼叫。
@MainActor
@Suite("HostUpdates 的連線建立通知")
struct HostUpdatesConnectedTests {
    final class ConnectedCount: @unchecked Sendable {
        var value = 0
    }

    @Test("第一次讀到快照通知一次;已連線期間再讀不通知")
    func notifiesOncePerConnection() async {
        let connection = FakeHostConnection()
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        let connectedCount = ConnectedCount()
        updates.onConnected = { connectedCount.value += 1 }

        await connection.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: []))
        await updates.load()
        await connection.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: []))
        await updates.load()

        #expect(connectedCount.value == 1)
    }

    @Test("失敗後重新連上:再通知一次")
    func notifiesAgainAfterReconnect() async {
        let connection = FakeHostConnection()
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        let connectedCount = ConnectedCount()
        updates.onConnected = { connectedCount.value += 1 }

        await connection.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: []))
        await updates.load()
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await updates.load()
        await connection.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: []))
        await updates.load()

        #expect(connectedCount.value == 2)
    }

    @Test("讀取失敗:不通知")
    func failureDoesNotNotify() async {
        let connection = FakeHostConnection()
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        let connectedCount = ConnectedCount()
        updates.onConnected = { connectedCount.value += 1 }

        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await updates.load()

        #expect(connectedCount.value == 0)
    }
}
