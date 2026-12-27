import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 中繼斷線重連不該被備援當成這組壞了(#1494、#1495):掉線後進入「接回中」,只有連續 2 次撥號失敗才換組;卡住不算。
@MainActor
@Suite("中繼掉線與自動備援")
struct RelayDropFailoverTests {
    let base = HostFailoverModelTests()

    func relayFirstHost() -> HostConfiguration {
        var host = HostConfiguration(name: "Studio", connection: HostFailoverModelTests.relayConnection)
            .addingConnection(.https(HostFailoverModelTests.address))
        host.automaticFailover = true
        host.allowsRelayFailover = true
        for entry in host.connections { host = host.settingIdentityPin(HostFailoverModelTests.pin, for: entry.id) }
        return host
    }

    @Test("中繼連上後掉線,重連第一次失敗:仍留在中繼(掉線本身不算一次連不上)")
    func dropThenOneFailedRedialStaysOnRelay() throws {
        let host = relayFirstHost()
        let (model, _) = base.makeModel(host)
        base.send(.connected, to: host, in: model)
        base.send(.dropped, to: host, in: model)
        base.send(.dialFailed(.unreachable), to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id, "掉線後只重連失敗一次,不該換到第二組")
    }

    @Test("中繼連上後掉線,重連超過 15 秒還在連:仍留在中繼(接回中忽略卡住)")
    func dropThenStalledStaysOnRelay() throws {
        let host = relayFirstHost()
        let (model, _) = base.makeModel(host)
        base.send(.connected, to: host, in: model)
        base.send(.dropped, to: host, in: model)
        base.send(.dialStalled, to: host, in: model)
        #expect(try model.failoverStatus(of: host.id)?.activeID == host.connections.element(at: 0).id, "接回中卡住不該換組")
    }
}
