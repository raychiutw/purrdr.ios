import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 主機已連上、herdr 還沒準備好(#1580):是自己的狀態,不是讀不到。
@MainActor
@Suite("HostUpdates:herdr 還沒準備好")
struct HostUpdatesHerdrNotReadyTests {
    @Test("讀到 herdr_unavailable:狀態是 herdr 還沒準備好,沒有可診斷的失敗;之後好了就通知連線建立", arguments: [
        HerdrUnreadiness.notInstalled, .notRunning, .undetermined,
    ])
    func notReadyIsItsOwnState(_ reason: HerdrUnreadiness) async {
        let connection = FakeHostConnection()
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        var connected = 0
        updates.onConnected = { connected += 1 }

        await connection.stub(.snapshot, failure: HostServiceError.herdrUnavailable(reason))
        await updates.load()

        #expect(updates.phase == .herdrNotReady(reason))
        #expect(updates.failureDescriptor == nil)
        #expect(connected == 0)

        await connection.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: []))
        await updates.load()

        #expect(updates.phase == .loaded)
        #expect(connected == 1)
    }

    @Test("主機回「herdr 沒好」的錯誤代表沒有其他來源:先前記下的來源清掉")
    func errorReplyClearsSources() async {
        let connection = FakeHostConnection()
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        var snapshot = HostSnapshot(version: "0.9.5", agents: [])
        snapshot.agentSources = [AgentSourceStatus(id: "nimbus", name: "Nimbus", state: .notRunning)]
        await connection.stub(.snapshot, snapshot)
        await updates.load()
        #expect(updates.agentSources == snapshot.agentSources)

        await connection.stub(.snapshot, failure: HostServiceError.herdrUnavailable(.notRunning))
        await updates.load()

        #expect(updates.agentSources == [])
    }

    @Test("「再試一次」不把它改回連線中(連線本來就在)")
    func retryKeepsTheState() async {
        let connection = FakeHostConnection()
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        await connection.stub(.snapshot, failure: HostServiceError.herdrUnavailable(.notRunning))
        await updates.load()

        updates.retry()

        #expect(updates.phase == .herdrNotReady(.notRunning))
    }
}
