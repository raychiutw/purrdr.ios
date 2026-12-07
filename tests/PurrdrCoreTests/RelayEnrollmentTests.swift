import Crypto
import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Synchronization
import Testing

/// 啟用中繼模式(#979):產生金鑰、向後台註冊雜湊、請主機安裝、記下主機公鑰。以替身驗證順序與失敗時不留半套設定。
@Suite("中繼模式:啟用流程")
struct RelayEnrollmentTests {
    static let endpoints = RelayEndpoints(
        hostTicket: URL(string: "https://backend.example.test/v1/relay/host-ticket")!, relay: URL(string: "wss://relay.example.test")!)
    static let noiseKey = Data(repeating: 0x7A, count: 32)
    static let fixedKey = Data((0..<32).map { UInt8($0) })

    final class FakeRelayInstallHost: RelayHostInstalling, @unchecked Sendable {
        let log = Mutex<[String]>([])
        var installFails = false
        var existingHash: String?
        var noisePublicKey: Data? = RelayEnrollmentTests.noiseKey
        var installedKey: String? { log.withLock { $0.first { $0.hasPrefix("install:") }.map { String($0.dropFirst(8)) } } }

        func hostNoisePublicKey() async throws -> Data {
            guard let noisePublicKey else { throw RelayEnrollmentError.hostLacksRelay }
            return noisePublicKey
        }

        func installedKeyHash() async throws -> String? { existingHash }

        func install(key: String, endpoints: RelayEndpoints) async throws {
            log.withLock { $0.append("install:\(key)") }
            if installFails { throw HostServiceError.connectionLost }
        }
    }

    final class FakeBackend: RelayPairingRegistering {
        let log = Mutex<[String]>([])
        func register(keyHash: String, name: String?) async throws { log.withLock { $0.append("register:\(keyHash):\(name ?? "-")") } }
        func revoke(keyHash: String) async throws { log.withLock { $0.append("revoke:\(keyHash)") } }
    }

    private func enrollment(_ host: FakeRelayInstallHost, _ backend: FakeBackend) -> RelayEnrollment {
        RelayEnrollment(host: host, backend: backend, randomKey: { Self.fixedKey })
    }

    static var fixedHash: String { Data(SHA256.hash(data: fixedKey)).map { String(format: "%02x", $0) }.joined() }

    @Test("啟用:後台只收到雜湊,主機收到金鑰,結果記下雜湊與主機公鑰")
    func enrollsWithHashOnlyAtBackend() async throws {
        let host = FakeRelayInstallHost()
        let backend = FakeBackend()

        let address = try await enrollment(host, backend).enroll(name: "Studio", endpoints: Self.endpoints)

        #expect(address.keyHash == Self.fixedHash)
        #expect(address.hostPublicKeyData == Self.noiseKey)
        #expect(backend.log.withLock { $0 } == ["register:\(Self.fixedHash):Studio"])
        let keyHex = Self.fixedKey.map { String(format: "%02x", $0) }.joined()
        #expect(host.installedKey == keyHex)
        // 金鑰本身不在後台的任何呼叫裡。
        #expect(!backend.log.withLock { $0 }.joined().contains(keyHex))
    }

    @Test("主機沒裝上:撤銷剛註冊的雜湊,不留半套設定,錯誤照原樣丟出")
    func installFailureRevokesBackendPairing() async throws {
        let host = FakeRelayInstallHost()
        host.installFails = true
        let backend = FakeBackend()

        await #expect(throws: HostServiceError.connectionLost) {
            _ = try await enrollment(host, backend).enroll(name: nil, endpoints: Self.endpoints)
        }
        #expect(backend.log.withLock { $0 } == ["register:\(Self.fixedHash):-", "revoke:\(Self.fixedHash)"])
    }

    @Test("主機的主機服務沒支援中繼模式:不向後台註冊任何東西")
    func hostWithoutRelayDoesNotTouchBackend() async throws {
        let host = FakeRelayInstallHost()
        host.noisePublicKey = nil
        let backend = FakeBackend()

        await #expect(throws: RelayEnrollmentError.hostLacksRelay) {
            _ = try await enrollment(host, backend).enroll(name: nil, endpoints: Self.endpoints)
        }
        #expect(backend.log.withLock { $0 }.isEmpty)
    }

    @Test("重新啟用:換上新金鑰後撤銷舊的雜湊")
    func reEnrollRevokesPreviousHash() async throws {
        let host = FakeRelayInstallHost()
        host.existingHash = String(repeating: "00", count: 32)
        let backend = FakeBackend()

        _ = try await enrollment(host, backend).enroll(name: nil, endpoints: Self.endpoints)

        #expect(backend.log.withLock { $0 }.last == "revoke:\(String(repeating: "00", count: 32))")
    }

    /// 在已取消的 Task 裡呼叫會失敗(像真的 URLSession 請求);只有沒被取消時才記錄。
    final class CancellationStrictBackend: RelayPairingRegistering {
        let log = Mutex<[String]>([])
        func register(keyHash: String, name: String?) async throws { log.withLock { $0.append("register:\(keyHash)") } }
        func revoke(keyHash: String) async throws {
            if Task.isCancelled { throw CancellationError() }
            log.withLock { $0.append("revoke:\(keyHash)") }
        }
    }

    final class SlowHost: RelayHostInstalling {
        let started = Mutex<Bool>(false)
        func hostNoisePublicKey() async throws -> Data { RelayEnrollmentTests.noiseKey }
        func installedKeyHash() async throws -> String? { nil }
        func install(key: String, endpoints: RelayEndpoints) async throws {
            started.withLock { $0 = true }
            try await suspendUntilCancelled()
        }
    }

    @Test("啟用途中被取消:丟出 CancellationError,後台那筆雜湊仍盡力撤銷(#1067)")
    func cancelledEnrollStillRevokes() async throws {
        let host = SlowHost()
        let backend = CancellationStrictBackend()
        let enrollment = RelayEnrollment(host: host, backend: backend, randomKey: { Self.fixedKey })
        let task = Task { try await enrollment.enroll(name: nil, endpoints: Self.endpoints) }
        await pollWhile { !host.started.withLock { $0 } }
        #expect(host.started.withLock { $0 })
        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(backend.log.withLock { $0 } == ["register:\(Self.fixedHash)", "revoke:\(Self.fixedHash)"])
    }

    @Test("中繼服務網址註冊後才取得:用註冊過的雜湊去要,主機收到那組網址")
    func endpointsResolvedAfterRegistration() async throws {
        let host = FakeRelayInstallHost()
        let backend = FakeBackend()
        let asked = Mutex<[String]>([])

        _ = try await enrollment(host, backend).enroll(name: "Studio") { keyHash in
            asked.withLock { $0.append(keyHash) }
            return Self.endpoints
        }

        #expect(asked.withLock { $0 } == [Self.fixedHash])
        #expect(host.installedKey != nil)
    }

    @Test("拿不到中繼服務網址:撤銷剛註冊的雜湊,不安裝到主機")
    func endpointFailureRevokesAndSkipsInstall() async throws {
        let host = FakeRelayInstallHost()
        let backend = FakeBackend()

        await #expect(throws: RelayEndpointError.notProvisioned) {
            _ = try await enrollment(host, backend).enroll(name: nil) { _ in throw RelayEndpointError.notProvisioned }
        }
        #expect(host.installedKey == nil)
        #expect(backend.log.withLock { $0 } == ["register:\(Self.fixedHash):-", "revoke:\(Self.fixedHash)"])
    }

    @Test("刪除中繼主機:後台撤銷雜湊")
    func removalRevokesBackendPairing() async throws {
        let backend = FakeBackend()
        let address = try #require(RelayAddress(keyHash: Self.fixedHash, hostPublicKey: String(repeating: "ab", count: 32)))

        await enrollment(FakeRelayInstallHost(), backend).revoke(address)

        #expect(backend.log.withLock { $0 } == ["revoke:\(Self.fixedHash)"])
    }
}
