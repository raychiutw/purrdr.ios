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
                let first = host.connections[0].id
        let second = host.connections[1].id
        let failover = HostFailover(host: host, startingAt: nil, unpaired: [second], now: Date())

        var engine = failover.rebuiltEngine(for: host, startingAt: first, unpaired: [second])

        #expect(engine.skipped[second] == .needsPairing)
        #expect(engine.noteFailure(.stuck, now: Date()) == .stay)
        #expect(engine.active == first)
    }

    @Test("某一組的身分改變:不重建整個引擎,只重置那一組(別組的封鎖不動)")
    func identityChangeDoesNotRebuildTheWholeEngine() {
        let pin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        var host = HostConfiguration(name: "Studio", connection: HostFailoverModelTests.sshConnection)
            .addingConnection(.https(HostFailoverModelTests.address))
        host.automaticFailover = true
        let httpsID = host.connections[1].id
        let before = HostFailover.Signature(host.settingIdentityPin(pin, for: httpsID))
        let first = HostFailover.Signature(host.settingIdentityPin(pin, for: httpsID))
        let replaced = HostFailover.Signature(host.settingIdentityPin(HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32)), for: httpsID))
        let recorded = HostFailover.Signature(host)

        #expect(!before.needsRebuild(for: replaced))
        #expect(before.replacedIdentities(in: replaced) == [httpsID])
        #expect(first.replacedIdentities(in: first).isEmpty)
        #expect(recorded.replacedIdentities(in: first).isEmpty)  // 第一次記下(沒有值 → 有值)不算改變
        #expect(!recorded.needsRebuild(for: first))
        // 結構改變才重建
        #expect(before.needsRebuild(for: HostFailover.Signature(host.selectingConnection(host.connections[1].id))))
    }
}
