import Foundation
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 手動指定「目前使用」時重建的備援引擎(#1271 審查修正):沒有權杖(未配對)的組仍然不能被換過去。
@MainActor
@Suite("備援引擎重建(未配對的組)")
struct HostFailoverRebuiltEngineTests {
    @Test("重建引擎時帶著未配對的組:卡住後不會換到沒有權杖的那組")
    func rebuiltEngineKeepsUnpaired() throws {
        var host = HostConfiguration(name: "Studio", connection: HostFailoverModelTests.sshConnection)
            .addingConnection(.https(HostFailoverModelTests.address))
        host.automaticFailover = true
                let first = try host.connections.element(at: 0).id
        let second = try host.connections.element(at: 1).id
        let failover = HostFailover(host: host, startingAt: nil, unpaired: [second], now: Date())

        var engine = failover.rebuiltEngine(for: host, startingAt: first, unpaired: [second])

        #expect(engine.skipped[second] == .needsPairing)
        #expect(engine.note(.down, now: Date()) == .stay)
        #expect(engine.active == first)
    }

    @Test("某一組的身分改變:不重建整個引擎,只重置那一組(別組的封鎖不動)")
    func identityChangeDoesNotRebuildTheWholeEngine() throws {
        let pin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        var host = HostConfiguration(name: "Studio", connection: HostFailoverModelTests.sshConnection)
            .addingConnection(.https(HostFailoverModelTests.address))
        host.automaticFailover = true
        let httpsID = try host.connections.element(at: 1).id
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
        #expect(try before.needsRebuild(for: HostFailover.Signature(host.selectingConnection(host.connections.element(at: 1).id))))
    }

    @Test("身分的定義涵蓋三種種類:SSH host key、中繼公鑰變了也算該組身分被換掉,別組不受影響(L1)")
    func signatureCoversAllIdentityKinds() throws {
        let pinA = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
        let pinB = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
        func ssh(_ pin: HostKeyFingerprint?) -> HostConfiguration.Connection {
            .openSSH(.init(endpoint: SSHEndpoint(host: "studio-mac", username: "ray"), hostKeyPin: pin), authentication: .password)
        }
        func relay(_ key: String) -> HostConfiguration.Connection {
            .relay(RelayAddress(keyHash: String(repeating: "a", count: 64), hostPublicKey: String(repeating: key, count: 64))!)
        }
        var host = HostConfiguration(name: "Studio", connection: ssh(pinA)).addingConnection(.https(HostFailoverModelTests.address))
            .addingConnection(relay("b"))
        host.automaticFailover = true
        let sshID = try host.connections.element(at: 0).id
        let relayID = try host.connections.element(at: 2).id
        let before = HostFailover.Signature(host)
        let sshChanged = HostFailover.Signature(host.replacingConnection(sshID, with: ssh(pinB)))
        let relayChanged = HostFailover.Signature(host.replacingConnection(relayID, with: relay("c")))
        #expect(before.replacedIdentities(in: sshChanged) == [sshID])
        #expect(before.replacedIdentities(in: relayChanged) == [relayID])
        #expect(!before.needsRebuild(for: sshChanged))
        #expect(!before.needsRebuild(for: relayChanged))
    }
}
