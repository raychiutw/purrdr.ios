import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// 還原舊版 app 加進主機的公鑰改走主機服務 `authorized_key.restore`(#869、raychiutw/purrdr.host#177)。
@Suite("還原公鑰:主機服務", .timeLimit(.minutes(1)))
struct HostServiceDeviceKeyRestoreTests {
    private static let key = SSHPublicKey(openSSH: "ssh-ed25519 AAAAC3Nza purrdr@iPhone")

    private static func restore(
        features: [String] = ["authorized_key_restore"],
        reply: @escaping @Sendable (HostServiceProtocol.AuthorizedKeyRestore) -> HostServiceProtocol.AuthorizedKeyRestoreResult
    ) -> (restore: HostServiceDeviceKeyRestore, service: InMemoryHostService) {
        let service = InMemoryHostService(features: features) { message in
            guard case .authorizedKeyRestore(let request) = message else { return [] }
            return [.authorizedKeyRestoreResult(reply(request))]
        }
        let connection = HTTPSHostConnection(transport: service, deviceToken: { "token-ok" })
        return (HostServiceDeviceKeyRestore(connection: connection), service)
    }

    @Test("送 authorized_key.restore 帶公鑰那一行,restored 對應到已還原")
    func restoredCarriesPublicKey() async throws {
        let (restore, service) = Self.restore { .init(requestId: $0.requestId, restored: true) }

        let outcome = try await restore.restore(Self.key)

        #expect(outcome == .restored)
        let requests = service.requests(of: "authorized_key.restore")
        #expect(requests.count == 1)
        guard case .authorizedKeyRestore(let request)? = requests.first else {
            Issue.record("沒有送出 authorized_key.restore")
            return
        }
        #expect(request.publicKey == Self.key.openSSH)
    }

    @Test("沒有改檔案的原因各自對應", arguments: [
        (HostServiceProtocol.AuthorizedKeyRestoreSkipped.notInstalledByPurrdr, DeviceKeyRestoreOutcome.notInstalledByPurrdr),
        (.alreadyRemoved, .alreadyRemoved),
        (.unrecognized, .nothingChanged),
    ])
    func skippedReasonsMap(
        reason: HostServiceProtocol.AuthorizedKeyRestoreSkipped, expected: DeviceKeyRestoreOutcome
    ) async throws {
        let (restore, _) = Self.restore { .init(requestId: $0.requestId, restored: false, reason: reason) }

        #expect(try await restore.restore(Self.key) == expected)
    }

    @Test("沒有 reason 也沒改任何檔案:沒有變更")
    func noReasonMeansNothingChanged() async throws {
        let (restore, _) = Self.restore { .init(requestId: $0.requestId, restored: false) }

        #expect(try await restore.restore(Self.key) == .nothingChanged)
    }

    @Test("administrators_pending 為 true:使用者檔案已還原時帶已還原,沒改任何檔案時只有待處理")
    func administratorsPending() async throws {
        let restoredAndPending = Self.restore { .init(requestId: $0.requestId, restored: true, administratorsPending: true) }
        let onlyPending = Self.restore { .init(requestId: $0.requestId, restored: false, administratorsPending: true) }

        #expect(try await restoredAndPending.restore.restore(Self.key) == .restoredAdministratorsPending)
        #expect(try await onlyPending.restore.restore(Self.key) == .administratorsPending)
    }

    @Test("host_write_failed、invalid_message、read_only_device 各自對應到錯誤", arguments: [
        (HostServiceProtocol.ErrorCode.hostWriteFailed, DeviceKeyRestoreError.hostWriteFailed("disk full") as any Error),
        (.invalidMessage, DeviceKeyRestoreError.invalidKey as any Error),
        (.readOnlyDevice, HostServiceError.readOnlyDevice as any Error),
    ])
    func errorCodesMap(code: HostServiceProtocol.ErrorCode, expected: any Error) async throws {
        let (restore, service) = Self.restore { .init(requestId: $0.requestId, restored: true) }
        service.fail("authorized_key.restore", code: code, message: "disk full")

        do {
            _ = try await restore.restore(Self.key)
            Issue.record("應該丟錯誤")
        } catch {
            #expect(String(describing: error) == String(describing: expected))
        }
    }

    @Test("主機服務沒宣告 authorized_key_restore(太舊):要求更新主機服務,不送訊息,不退回 SSH")
    func outdatedHostService() async throws {
        let (restore, service) = Self.restore(features: []) { .init(requestId: $0.requestId, restored: true) }

        do {
            _ = try await restore.restore(Self.key)
            Issue.record("應該丟錯誤")
        } catch HostServiceError.hostServiceUpdateRequired(let feature, _) {
            #expect(feature == .authorizedKeyRestore)
        }
        #expect(service.requests(of: "authorized_key.restore").isEmpty)
    }
}
