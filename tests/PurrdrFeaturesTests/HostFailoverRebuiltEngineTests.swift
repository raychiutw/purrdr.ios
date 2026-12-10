import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 手動指定「目前使用」時重建的備援引擎(#1271 審查修正):沒有權杖(未配對)的組仍然不能被換過去。
@MainActor
@Suite("備援引擎重建(未配對的組)")
struct HostFailoverRebuiltEngineTests {
    @Test("重建引擎時帶著未配對的組:卡住後不會換到沒有權杖的那組")
    func rebuiltEngineKeepsUnpaired() {
        var host = HostConfiguration(name: "Studio", connection: HostFailoverModelTests.sshConnection)
            .addingConnection(.https(HostFailoverModelTests.address))
        host.automaticFailover = true
        host.hostIdentityPin = HostFailoverModelTests.pin
        let first = host.connections[0].id
        let second = host.connections[1].id
        let failover = HostFailover(host: host, startingAt: nil, unpaired: [second], now: Date())

        var engine = failover.rebuiltEngine(for: host, startingAt: first, unpaired: [second])

        #expect(engine.skipped[second] == .needsPairing)
        #expect(engine.noteFailure(.stuck, identityPinned: true, now: Date()) == .stay)
        #expect(engine.active == first)
    }
}
