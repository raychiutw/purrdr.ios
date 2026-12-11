import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// `HostUpdates` 給備援引擎的訊號(#1271):連線中超過 15 秒、每一次讀取失敗(含訊息相同的連續失敗)、讀到快照。
@MainActor
@Suite("HostUpdates 的備援訊號")
struct HostUpdatesFailoverSignalTests {
    final class Seen: @unchecked Sendable {
        var kinds: [String] = []
    }

    func record(_ updates: HostUpdates) -> Seen {
        let seen = Seen()
        updates.failoverObserver = { signal in
            switch signal {
            case .connected: seen.kinds.append("connected")
            case .lost: seen.kinds.append("lost")
            case .failed: seen.kinds.append("failed")
            case .connectingStuck: seen.kinds.append("stuck")
            }
        }
        return seen
    }

    @Test("連線中超過 15 秒送 stuck(等待長度 15 秒)")
    func stuckAfterThreshold() async throws {
        let sleeper = RecordingSleeper(fires: { $0 == .seconds(15) })
        let updates = HostUpdates(client: HerdrClient(connection: FakeHostConnection()), sleep: sleeper.sleep)
        let seen = record(updates)
        try await waitUntil { await MainActor.run { seen.kinds.contains("stuck") } }
        #expect(await sleeper.requested.contains(.seconds(15)))
    }

    @Test("同樣的錯誤連續失敗兩次,送兩次 failed(不能因為狀態文字相同被吞掉)")
    func identicalFailuresAreEachSignalled() async {
        let connection = FakeHostConnection()
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        let seen = record(updates)
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await updates.load()
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await updates.load()
        #expect(seen.kinds.filter { $0 == "failed" }.count == 2)
    }

    @Test("讀到快照送 connected")
    func snapshotSignalsConnected() async {
        let connection = FakeHostConnection()
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        let seen = record(updates)
        await connection.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: []))
        await updates.load()
        #expect(seen.kinds == ["connected"])
    }

    @Test("連上之後掉線:先送 lost、再送 failed;沒連上過的失敗不送 lost;後續連續失敗不重複送 lost")
    func lostIsSentOnlyWhenALoadedConnectionBreaks() async {
        let connection = FakeHostConnection()
        let updates = HostUpdates(client: HerdrClient(connection: connection), sleep: RecordingSleeper().sleep)
        let seen = record(updates)
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await updates.load()
        #expect(seen.kinds == ["failed"], "從沒連上過,不算掉線")

        await connection.stub(.snapshot, HostSnapshot(version: "0.9.5", agents: []))
        await updates.load()
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await updates.load()
        await connection.stub(.snapshot, failure: HostServiceError.unreachable)
        await updates.load()
        #expect(seen.kinds == ["failed", "connected", "lost", "failed", "failed"])
    }
}
