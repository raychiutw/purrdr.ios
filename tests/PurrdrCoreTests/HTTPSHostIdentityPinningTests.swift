import Crypto
import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// HTTPS 主機身分釘選(purrdr.ios#903):握手帶挑戰、驗簽章、比對第一次記下的指紋。
@Suite("HTTPS 主機身分釘選")
struct HTTPSHostIdentityPinningTests {
    private static func connection(to service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    private static func settings(key: Curve25519.Signing.PrivateKey?, tamper: Bool = false) -> FakeHostService.Settings {
        var settings = FakeHostService.Settings()
        settings.identityKey = key
        settings.tamperIdentitySignature = tamper
        return settings
    }

    @Test("hello 帶隨機挑戰,每次連線都不同")
    func helloCarriesFreshChallenge() async throws {
        let service = try await FakeHostService.start(Self.settings(key: Curve25519.Signing.PrivateKey()))
        defer { Task { await service.stop() } }
        for _ in 0..<2 { _ = try await HerdrClient(connection: Self.connection(to: service)).snapshot() }
        let challenges = service.log.messages.compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["challenge"] as? String
        }
        #expect(challenges.count == 2)
        #expect(Set(challenges).count == 2)
        #expect(challenges.allSatisfy { $0.count == 64 })
    }

    @Test("第一次連線記下公鑰指紋,之後同一把金鑰通過")
    func firstUseRemembersThenAccepts() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let service = try await FakeHostService.start(Self.settings(key: key))
        defer { Task { await service.stop() } }
        let remembered = Mutex<[HostKeyFingerprint]>([])
        let first = Self.connection(to: service)
        first.identityPinning.configure(pin: nil) { fingerprint in remembered.withLock { $0.append(fingerprint) } }
        _ = try await HerdrClient(connection: first).snapshot()
        let expected = HostKeyFingerprint(rawPublicKey: key.publicKey.rawRepresentation)
        #expect(remembered.withLock { $0 } == [expected])
        #expect(first.identityPinning.pin == expected)

        let later = Self.connection(to: service)
        later.identityPinning.configure(pin: expected)
        _ = try await HerdrClient(connection: later).snapshot()
        #expect(later.identityPinning.observed == expected)
    }

    @Test("公鑰和記下的不一樣:擋下,錯誤帶出示的與記下的指紋")
    func mismatchIsBlocked() async throws {
        let service = try await FakeHostService.start(Self.settings(key: Curve25519.Signing.PrivateKey()))
        defer { Task { await service.stop() } }
        let pinned = HostKeyFingerprint(rawPublicKey: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)
        let connection = Self.connection(to: service)
        connection.identityPinning.configure(pin: pinned)
        do {
            _ = try await HerdrClient(connection: connection).snapshot()
            Issue.record("應該被擋下")
        } catch HostServiceError.hostIdentityChanged(let presented, let expected) {
            #expect(expected == pinned)
            #expect(presented != pinned)
        }
    }

    @Test("簽章不對:擋下")
    func badSignatureIsBlocked() async throws {
        let service = try await FakeHostService.start(Self.settings(key: Curve25519.Signing.PrivateKey(), tamper: true))
        defer { Task { await service.stop() } }
        await #expect(throws: HostServiceError.hostIdentityInvalid) {
            _ = try await HerdrClient(connection: Self.connection(to: service)).snapshot()
        }
    }

    @Test("主機不支援身分(舊版):沒釘過維持現狀、釘過就擋下")
    func unsupportedHost() async throws {
        let service = try await FakeHostService.start(Self.settings(key: nil))
        defer { Task { await service.stop() } }
        let plain = Self.connection(to: service)
        _ = try await HerdrClient(connection: plain).snapshot()
        #expect(plain.identityPinning.pin == nil)

        let pinned = HostKeyFingerprint(rawPublicKey: Data(repeating: 7, count: 32))
        let strict = Self.connection(to: service)
        strict.identityPinning.configure(pin: pinned)
        await #expect(throws: HostServiceError.hostIdentityMissing(pinned: pinned)) {
            _ = try await HerdrClient(connection: strict).snapshot()
        }
    }
}
