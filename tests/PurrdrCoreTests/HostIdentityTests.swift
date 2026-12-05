import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

@testable import PurrdrCore

/// HTTPS 主機身分釘選(0.58.0、raychiutw/purrdr.host#204、#903):首次配對記下簽章公鑰,之後不符一定擋下。
@Suite("HTTPS 主機身分釘選")
struct HostIdentityTests {
    private static let challenge = Data((0..<32).map { UInt8($0) })

    // MARK: - 規則(純函式)

    @Test("沒有 host_identity(舊版主機服務):維持現狀")
    func unsupported() {
        #expect(HostIdentityCheck.evaluate(identity: nil, challenge: Self.challenge, pinned: nil) == .unsupported)
    }

    @Test("簽章正確、還沒釘選:第一次看到,回傳要記下的公鑰")
    func firstSeen() {
        let fixture = HostIdentityFixture()
        let identity = fixture.identity(challenge: Self.challenge)
        #expect(HostIdentityCheck.evaluate(identity: identity, challenge: Self.challenge, pinned: nil) == .firstSeen(fixture.pin))
    }

    @Test("簽章正確、公鑰與釘選相同:通過")
    func verified() {
        let fixture = HostIdentityFixture()
        let identity = fixture.identity(challenge: Self.challenge)
        #expect(HostIdentityCheck.evaluate(identity: identity, challenge: Self.challenge, pinned: fixture.pin) == .verified)
    }

    @Test("簽章正確但公鑰與釘選不同:擋下,指紋兩邊都帶")
    func changed() {
        let presented = HostIdentityFixture(seed: 2)
        let pinned = HostIdentityFixture(seed: 1)
        let outcome = HostIdentityCheck.evaluate(
            identity: presented.identity(challenge: Self.challenge), challenge: Self.challenge, pinned: pinned.pin)
        #expect(outcome == .changed(presented: presented.pin, pinned: pinned.pin))
        #expect(presented.pin.fingerprint != pinned.pin.fingerprint)
    }

    @Test("簽的是別的挑戰(重放)、沒有簽章、簽章被竄改:都是 invalid")
    func invalidSignatures() {
        var replay = HostIdentityFixture()
        replay.signsWrongChallenge = true
        #expect(HostIdentityCheck.evaluate(identity: replay.identity(challenge: Self.challenge), challenge: Self.challenge, pinned: nil) == .invalid)

        var unsigned = HostIdentityFixture()
        unsigned.omitsSignature = true
        #expect(HostIdentityCheck.evaluate(identity: unsigned.identity(challenge: Self.challenge), challenge: Self.challenge, pinned: unsigned.pin) == .invalid)

        var tampered = HostIdentityFixture().identity(challenge: Self.challenge)
        tampered.challengeSignature = String(repeating: "0", count: 128)
        #expect(HostIdentityCheck.evaluate(identity: tampered, challenge: Self.challenge, pinned: nil) == .invalid)
    }

    @Test("公鑰格式不對(長度、大寫)不是釘選")
    func pinFormat() {
        #expect(HostIdentityPin(signingPublicKey: "abcd") == nil)
        #expect(HostIdentityPin(signingPublicKey: String(repeating: "A", count: 64)) == nil)
        #expect(HostIdentityPin(signingPublicKey: String(repeating: "a", count: 64)) != nil)
    }

    // MARK: - Keychain 儲存格式

    @Test("主機設定帶著釘選存取;舊資料沒有就是 nil")
    func configurationRoundTrip() throws {
        let address = try #require(HostServiceAddress("studio.tail1234.ts.net"))
        var host = HostConfiguration(name: "Studio", hostService: address)
        #expect(host.hostIdentityPin == nil)
        let pin = HostIdentityFixture().pin
        host.hostIdentityPin = pin
        let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(host))
        #expect(decoded.hostIdentityPin == pin)
        let legacy = try JSONDecoder().decode(
            HostConfiguration.self, from: JSONEncoder().encode(HostConfiguration(name: "Studio", hostService: address)))
        #expect(legacy.hostIdentityPin == nil)
    }

    // MARK: - 連線

    private func connection(
        to service: FakeHostService, pinned: HostIdentityPin?, recorded: Recorded
    ) -> HTTPSHostConnection {
        HTTPSHostConnection(
            address: service.address, deviceToken: { "token-ok" }, appVersion: "9.9.9",
            identity: HostIdentityGuard(pinned: pinned) { recorded.record($0) })
    }

    final class Recorded: Sendable {
        private let pins = Mutex<[HostIdentityPin]>([])
        func record(_ pin: HostIdentityPin) { pins.withLock { $0.append(pin) } }
        var all: [HostIdentityPin] { pins.withLock { $0 } }
    }

    @Test("hello 一律帶 challenge:32 位元組小寫十六進位、每次連線不同")
    func helloCarriesFreshChallenge() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion))
        defer { Task { await service.stop() } }
        for _ in 0..<2 {
            let connection = HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }, appVersion: "9.9.9", identity: HostIdentityGuard(pinned: nil) { _ in })
            _ = try await connection.hostServiceInfo()
            await connection.disconnect()
        }
        let hellos = try service.log.messages.compactMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }.filter { $0["type"] as? String == "hello" }
        let challenges = hellos.compactMap { $0["challenge"] as? String }
        #expect(challenges.count == 2)
        #expect(Set(challenges).count == 2)
        #expect(challenges.allSatisfy { $0.count == 64 && Data(hexString: $0) != nil })
    }

    @Test("首次連線(沒有釘選):通過並回報要記下的公鑰")
    func firstConnectionRecordsPin() async throws {
        let fixture = HostIdentityFixture()
        let service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion, identity: fixture))
        defer { Task { await service.stop() } }
        let recorded = Recorded()
        let connection = connection(to: service, pinned: nil, recorded: recorded)
        _ = try await connection.hostServiceInfo()
        await connection.disconnect()
        #expect(recorded.all == [fixture.pin])
    }

    @Test("釘選相符:通過、不重複記錄")
    func matchingPinPasses() async throws {
        let fixture = HostIdentityFixture()
        let service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion, identity: fixture))
        defer { Task { await service.stop() } }
        let recorded = Recorded()
        let connection = connection(to: service, pinned: fixture.pin, recorded: recorded)
        _ = try await connection.hostServiceInfo()
        await connection.disconnect()
        #expect(recorded.all.isEmpty)
    }

    @Test("釘選不符:擋下,操作丟 hostIdentityChanged(帶兩邊指紋),不記錄新公鑰")
    func mismatchedPinBlocks() async throws {
        let pinned = HostIdentityFixture(seed: 1)
        let impostor = HostIdentityFixture(seed: 2)
        let service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion, identity: impostor))
        defer { Task { await service.stop() } }
        let recorded = Recorded()
        let connection = connection(to: service, pinned: pinned.pin, recorded: recorded)
        await #expect(throws: HostServiceError.hostIdentityChanged(presented: impostor.pin.fingerprint, pinned: pinned.pin.fingerprint)) {
            _ = try await HerdrClient(connection: connection).snapshot()
        }
        // 不是一次性:再試一次還是擋。
        await #expect(throws: HostServiceError.hostIdentityChanged(presented: impostor.pin.fingerprint, pinned: pinned.pin.fingerprint)) {
            _ = try await connection.hostServiceInfo()
        }
        await connection.disconnect()
        #expect(recorded.all.isEmpty)
    }

    @Test("簽章不對(重放別次的簽章):即使公鑰相同也擋下")
    func badSignatureBlocks() async throws {
        var fixture = HostIdentityFixture()
        fixture.signsWrongChallenge = true
        let service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion, identity: fixture))
        defer { Task { await service.stop() } }
        let connection = connection(to: service, pinned: fixture.pin, recorded: Recorded())
        await #expect(throws: HostServiceError.hostIdentityInvalid) { _ = try await connection.hostServiceInfo() }
        await connection.disconnect()
    }

    @Test("主機不支援(舊版主機服務沒有 host_identity):維持現狀,照常連線、不記錄")
    func unsupportedHostStillConnects() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: FakeHostService.currentVersion))
        defer { Task { await service.stop() } }
        let recorded = Recorded()
        let connection = connection(to: service, pinned: nil, recorded: recorded)
        _ = try await connection.hostServiceInfo()
        await connection.disconnect()
        #expect(recorded.all.isEmpty)
    }
}
