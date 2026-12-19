import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 中繼斷線重連不該被備援當成這組壞了(診斷用重現):`HostUpdates` 掉線時依序送 `.lost` 與 `.failed`。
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
    func dropThenOneFailedRedialStaysOnRelay() {
        let host = relayFirstHost()
        let (model, _) = base.makeModel(host)
        base.send(.connected, to: host, in: model)
        // 掉線:HostUpdates 先送 .lost 再送 .failed(同一個錯誤)。
        base.send(.lost(RelayConnectionError.closed(code: 1006)), to: host, in: model)
        base.send(.failed(RelayConnectionError.closed(code: 1006)), to: host, in: model)
        // 中繼自己重連第一次失敗。
        base.send(.failed(HostServiceError.unreachable), to: host, in: model)
        #expect(model.failoverStatus(of: host.id)?.activeID == host.connections[0].id, "掉線後只重連失敗一次,不該換到第二組")
    }

    @Test("中繼連上後掉線,重連超過 15 秒還在連:仍留在中繼(卡住要算在重連真的失敗之後)")
    func dropThenStuckStaysOnRelay() {
        let host = relayFirstHost()
        let (model, _) = base.makeModel(host)
        base.send(.connected, to: host, in: model)
        base.send(.lost(RelayConnectionError.closed(code: 1006)), to: host, in: model)
        base.send(.failed(RelayConnectionError.closed(code: 1006)), to: host, in: model)
        base.send(.connectingStuck, to: host, in: model)
        #expect(model.failoverStatus(of: host.id)?.activeID == host.connections[0].id, "掉線後重連中超過 15 秒,不該立刻換組")
    }
}
