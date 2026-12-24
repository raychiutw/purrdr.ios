import Foundation
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import Synchronization
import Testing

/// 假的配對連線端:照劇本回狀態;`keepsOpen` 時串流不結束,由測試控制。
@MainActor
final class FakeRelayPairing {
    private(set) var invitations: [RelayPairingInvitation] = []
    private(set) var deviceNames: [String] = []
    var hostKey = Data(repeating: 0xAB, count: 32)
    var statuses: [RelayPairingStatus] = []
    var failure: (any Error)?
    var keepsOpen = false
    private var continuation: AsyncThrowingStream<RelayPairingStatus, any Error>.Continuation?

    func pair(
        _ invitation: RelayPairingInvitation, _ deviceName: String, _ onHostPublicKey: @escaping @Sendable (Data) -> Void
    ) -> AsyncThrowingStream<RelayPairingStatus, any Error> {
        invitations.append(invitation)
        deviceNames.append(deviceName)
        let statuses = statuses
        let failure = failure
        let key = hostKey
        let keepsOpen = keepsOpen
        let (stream, continuation) = AsyncThrowingStream<RelayPairingStatus, any Error>.makeStream()
        onHostPublicKey(key)
        for status in statuses { continuation.yield(status) }
        if keepsOpen {
            self.continuation = continuation
        } else if let failure {
            continuation.finish(throwing: failure)
        } else {
            continuation.finish()
        }
        return stream
    }

    func send(_ status: RelayPairingStatus) { continuation?.yield(status) }
}

/// 測試用的時鐘:每次等待前進一秒。
final class StepClock: Sendable {
    private let seconds = Mutex<Double>(0)
    private let sleepCount = Mutex<Int>(0)
    let base = Date(timeIntervalSince1970: 1_800_000_000)

    var now: Date { base.addingTimeInterval(seconds.withLock { $0 }) }
    var sleeps: Int { sleepCount.withLock { $0 } }

    /// 第 `limit` 次等待時取消(結束倒數迴圈),之前每次前進一秒。
    func sleep(cancellingAt limit: Int) -> Sleep {
        { [self] _ in
            let count = sleepCount.withLock { value -> Int in
                value += 1
                return value
            }
            if count >= limit { throw CancellationError() }
            seconds.withLock { $0 += 1 }
        }
    }
}

/// 純中繼配對的狀態機(#1045、#1046、purrdr.host#ADR-0032):不需要登入或權杖;待核准顯示驗證碼與倒數;核准後存權杖、app 金鑰與中繼主機;條件不符不送配對請求。
@MainActor
@Suite("純中繼配對:畫面 model")
struct RelayPairingModelTests {
    static let keyHash = String(repeating: "ab", count: 32)
    static let fingerprint = String(repeating: "cd", count: 32)
    static let appKey = String(repeating: "7a", count: 32)
    static let pairingAppKey = String(repeating: "ef", count: 32)
    static let relayFields =
        "&relay_key_hash=\(keyHash)&host_fingerprint=\(fingerprint)&relay_url=https%3A%2F%2Frelay.example.test&pairing_app_key=\(pairingAppKey)"

    static let pinnedCD = ConnectionIdentity.relayPublicKey(String(repeating: "cd", count: 32))
    static let fingerprintAB = RelayPairingInvitation.fingerprint(ofHostPublicKey: Data(repeating: 0xAB, count: 32))

    static func invitation(relay: Bool = true, hostKey: Data? = nil) throws -> RelayPairingInvitation {
        var link = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA"
        if relay { link += relayFields }
        if let hostKey {
            link = link.replacingOccurrences(of: "host_fingerprint=\(fingerprint)", with: "host_fingerprint=\(RelayPairingInvitation.fingerprint(ofHostPublicKey: hostKey))")
        }
        let url = try #require(URL(string: link))
        return try #require(RelayPairingInvitation(link: url))
    }

    final class Saved {
        var hosts: [(host: HostConfiguration, token: String, appKey: String)] = []
        var error: (any Error)?
        /// 存檔時收到的預期主機身分(每次存檔一筆)。
        var expected: [ExpectedHostIdentity?] = []
    }

    struct SaveFailure: Error {}

    static func model(
        _ pairing: FakeRelayPairing, saved: Saved = Saved(), clock: StepClock = StepClock(), sleep: Sleep? = nil
    ) -> RelayPairingModel {
        RelayPairingModel(
            deviceName: "Ray 的 iPhone",
            pair: { invitation, name, onKey in pairing.pair(invitation, name, onKey) },
            saveHost: { host, token, appKey, expected in
                if let error = saved.error { throw error }
                saved.expected.append(expected)
                saved.hosts.append((host, token, appKey))
            },
            now: { clock.now }, sleep: sleep ?? { _ in })
    }

    /// 讓出執行緒直到條件成立(有上限,不卡死)。
    static func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<2000 {
            if condition() { return }
            await Task.yield()
        }
    }

    @Test("待核准再核准:顯示驗證碼,核准後存下裝置權杖與中繼主機(身分釘選用握手拿到的主機公鑰)")
    func pendingThenApproved() async throws {
        let pairing = FakeRelayPairing()
        let clock = StepClock()
        let expires = ISO8601DateFormatter().string(from: clock.base.addingTimeInterval(600))
        pairing.statuses = [.pending(verificationCode: "123456", expiresAt: expires), .approved(deviceToken: "purrdr_dt_abc", appKey: Self.appKey)]
        let saved = RelayPairingModelTests.Saved()
        let model = Self.model(pairing, saved: saved, clock: clock)

        await model.run(try Self.invitation())

        #expect(model.phase == .approved)
        #expect(pairing.deviceNames == ["Ray 的 iPhone"])
        let entry = try #require(saved.hosts.first)
        #expect(entry.token == "purrdr_dt_abc")
        #expect(entry.appKey == Self.appKey)
        guard case .relay(let address) = entry.host.connection else {
            Issue.record("存下的不是中繼主機")
            return
        }
        #expect(address.keyHash == Self.keyHash)
        #expect(address.relayURL == "https://relay.example.test")
        #expect(address.hostPublicKey == String(repeating: "ab", count: 32))
        #expect(entry.host.name == "studio.example.ts.net")
        #expect(model.savedHost?.id == entry.host.id)
    }

    @Test("重新配對(#1375):QR 的主機指紋不是這組釘住公鑰的指紋,掃描當下就中止:不連線、不送核准請求、不存任何東西")
    func scanTimeFingerprintMismatchNeverConnects() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)
        model.requireHostPublicKey(String(repeating: "cd", count: 32))

        await model.run(try Self.invitation(hostKey: Data(repeating: 0xAB, count: 32)))

        #expect(model.phase == .problem(.differentHost))
        #expect(pairing.invitations.isEmpty)
        #expect(saved.hosts.isEmpty)
    }

    @Test("重新配對遇到主機重裝(2026-12-16):掃描當下停下來請使用者確認,確認前不連線、不送核准請求、不存任何東西")
    func reinstalledHostAsksBeforeConnecting() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)
        model.requireHostPublicKey(String(repeating: "cd", count: 32), allowingIdentityChange: true)

        await model.run(try Self.invitation(hostKey: Data(repeating: 0xAB, count: 32)))

        #expect(model.phase == .confirmingIdentityChange)
        #expect(pairing.invitations.isEmpty)
        #expect(saved.hosts.isEmpty)
        #expect(model.identityApproval == .awaitingConfirmation(old: Self.pinnedCD, newFingerprint: Self.fingerprintAB))
    }

    @Test("重新配對遇到主機重裝:使用者確認「是同一台」後才連線、核准並存下,存檔時帶著已確認")
    func acceptingTheNewIdentityCompletesPairing() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)
        model.requireHostPublicKey(String(repeating: "cd", count: 32), allowingIdentityChange: true)
        await model.run(try Self.invitation(hostKey: Data(repeating: 0xAB, count: 32)))

        model.acceptIdentityChange()
        await model.settled()

        #expect(model.phase == .approved)
        #expect(model.identityApproval == .accepted(old: Self.pinnedCD, fingerprint: Self.fingerprintAB))
        #expect(saved.hosts.count == 1)
        #expect(saved.expected == [.acceptedFingerprint(Self.fingerprintAB)])
        #expect(pairing.invitations.count == 1)
    }

    @Test("確認接受 A 之後握手出現第三把公鑰 B:擋下,不存,剛拿到的權杖撤銷後丟棄")
    func acceptedKeyDoesNotAdmitAThirdKey() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "fresh", appKey: Self.appKey)]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)
        model.requireHostPublicKey(String(repeating: "cd", count: 32), allowingIdentityChange: true)
        var discarded: [String] = []
        model.unwantedTokenDiscarder = { _, token, _ in discarded.append(token) }
        await model.run(try Self.invitation(hostKey: Data(repeating: 0xAB, count: 32)))
        pairing.hostKey = Data(repeating: 0xEF, count: 32)

        model.acceptIdentityChange()
        await model.settled()

        #expect(model.phase == .problem(.differentHost))
        #expect(saved.hosts.isEmpty)
        #expect(discarded == ["fresh"])
    }

    @Test("確認之後重新掃描:回到只接受釘住的身分,會再問一次,不沿用上次的確認")
    func rescanAfterAcceptingAsksAgain() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)
        model.requireHostPublicKey(String(repeating: "cd", count: 32), allowingIdentityChange: true)
        await model.run(try Self.invitation(hostKey: Data(repeating: 0xAB, count: 32)))
        model.acceptIdentityChange()
        await model.settled()
        #expect(model.phase == .approved)

        model.begin(try Self.invitation(hostKey: Data(repeating: 0x77, count: 32)))
        await model.settled()

        #expect(model.phase == .confirmingIdentityChange)
        #expect(model.identityApproval == .awaitingConfirmation(old: Self.pinnedCD, newFingerprint: RelayPairingInvitation.fingerprint(ofHostPublicKey: Data(repeating: 0x77, count: 32))))
        #expect(saved.hosts.count == 1)
    }

    @Test("重新配對遇到主機重裝:取消什麼都不做,回到掃描前;重新掃描仍會再問,不沿用上次的確認")
    func decliningTheNewIdentityChangesNothing() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)
        model.requireHostPublicKey(String(repeating: "cd", count: 32), allowingIdentityChange: true)
        await model.run(try Self.invitation(hostKey: Data(repeating: 0xAB, count: 32)))

        model.declineIdentityChange()

        #expect(model.phase == .idle)
        #expect(pairing.invitations.isEmpty)
        #expect(saved.hosts.isEmpty)
        #expect(model.identityApproval == nil)
        await model.run(try Self.invitation(hostKey: Data(repeating: 0xAB, count: 32)))
        #expect(model.phase == .confirmingIdentityChange)
    }

    @Test("重新配對(#1375):QR 指紋相符(釘住的公鑰)照常配對並存下")
    func pinnedHostKeyMatchApproves() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)
        model.requireHostPublicKey(String(repeating: "AB", count: 32))

        await model.run(try Self.invitation(hostKey: Data(repeating: 0xAB, count: 32)))

        #expect(model.phase == .approved)
        #expect(saved.hosts.count == 1)
    }

    @Test("備援(#1375):QR 指紋相符但握手的公鑰不同,核准時才發現:不存,剛拿到的權杖不等待地撤銷再丟棄")
    func approvedOnADifferentHostDiscardsTheToken() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "fresh-token", appKey: Self.appKey)]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)
        model.requireHostPublicKey(String(repeating: "cd", count: 32))
        var discarded: [(address: RelayAddress, token: String, appKey: String)] = []
        model.unwantedTokenDiscarder = { address, token, appKey in discarded.append((address, token, appKey)) }

        await model.run(try Self.invitation(hostKey: Data(repeating: 0xCD, count: 32)))

        #expect(model.phase == .problem(.differentHost))
        #expect(saved.hosts.isEmpty)
        #expect(discarded.count == 1)
        #expect(discarded.first?.token == "fresh-token")
        #expect(discarded.first?.appKey == Self.appKey)
        #expect(discarded.first?.address.keyHash == Self.keyHash)
        #expect(discarded.first?.address.hostPublicKey == String(repeating: "ab", count: 32))
    }

    @Test("存檔時才發現不是同一台主機(#1375):說明是不同主機而不是存檔失敗,剛拿到的權杖同樣撤銷後丟棄")
    func differentHostAtSaveIsNotASaveFailure() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "fresh-token", appKey: Self.appKey)]
        let saved = Saved()
        saved.error = RelayHostSupportError.differentHost
        let model = Self.model(pairing, saved: saved)
        var discarded: [String] = []
        model.unwantedTokenDiscarder = { _, token, _ in discarded.append(token) }

        await model.run(try Self.invitation())

        #expect(model.phase == .problem(.differentHost))
        #expect(discarded == ["fresh-token"])
        #expect(model.savedHost == nil)
    }

    @Test("存好的主機可以換成實際的那台(併進既有主機時用既有的 id 與名稱)")
    func savedHostResolverReplacesTheTemporaryHost() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]
        let existing = HostConfiguration(name: "書房主機", hostService: HostServiceAddress("study.tail1234.ts.net")!)
        let model = Self.model(pairing)
        model.savedHostResolver = { _ in existing }

        await model.run(try Self.invitation())

        #expect(model.savedHost?.id == existing.id)
        #expect(model.savedHost?.name == "書房主機")
    }

    @Test("完成文字:新增一組說已加入;更新既有那組(重新配對、換服務)說已更新中繼連線")
    func completionMessageDependsOnAddingOrUpdating() async throws {
        let existing = HostConfiguration(name: "書房主機", hostService: HostServiceAddress("study.tail1234.ts.net")!)
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]
        let model = Self.model(pairing)
        model.savedHostResolver = { _ in existing }

        await model.run(try Self.invitation())
        #expect(model.completionMessage == "書房主機 was added.")

        let updating = Self.model(pairing)
        updating.updatesExistingConnection = true
        updating.savedHostResolver = { _ in existing }
        await updating.run(try Self.invitation())
        #expect(updating.completionMessage == "Updated the relay connection for 書房主機.")
    }

    @Test("待核准:帶出驗證碼、到期時間與剩餘秒數;時間格式讀不懂時只顯示等待")
    func pendingShowsCodeAndRemaining() async throws {
        let pairing = FakeRelayPairing()
        pairing.keepsOpen = true
        let clock = StepClock()
        let expires = ISO8601DateFormatter().string(from: clock.base.addingTimeInterval(600))
        pairing.statuses = [.pending(verificationCode: "123456", expiresAt: expires)]
        let model = Self.model(pairing, clock: clock)

        model.begin(try Self.invitation())
        await Self.waitUntil { model.isWaitingForApproval }

        #expect(model.phase == .pending(verificationCode: "123456", expiresAt: clock.base.addingTimeInterval(600)))
        #expect(model.remainingSeconds == 600)
        model.cancel()

        let unreadable = FakeRelayPairing()
        unreadable.keepsOpen = true
        unreadable.statuses = [.pending(verificationCode: "654321", expiresAt: "not a date")]
        let other = Self.model(unreadable)
        other.begin(try Self.invitation())
        await Self.waitUntil { other.isWaitingForApproval }
        #expect(other.phase == .pending(verificationCode: "654321", expiresAt: nil))
        #expect(other.remainingSeconds == nil)
        other.cancel()
    }

    @Test("待核准帶 approval_id:記下這次配對自己的核准請求識別;舊主機沒帶是 nil;重新掃描就清掉")
    func pendingRemembersApprovalID() async throws {
        let pairing = FakeRelayPairing()
        pairing.keepsOpen = true
        pairing.statuses = [.pending(verificationCode: "123456", expiresAt: "2099-01-01T00:00:00Z", approvalID: "9f2c41d07ab3e655")]
        let model = Self.model(pairing)
        model.begin(try Self.invitation())
        await Self.waitUntil { model.isWaitingForApproval }
        #expect(model.approvalID == "9f2c41d07ab3e655")

        model.cancel()
        #expect(model.approvalID == "9f2c41d07ab3e655")
        model.reset()
        #expect(model.approvalID == nil)

        let legacy = FakeRelayPairing()
        legacy.keepsOpen = true
        legacy.statuses = [.pending(verificationCode: "654321", expiresAt: "2099-01-01T00:00:00Z")]
        let old = Self.model(legacy)
        old.begin(try Self.invitation())
        await Self.waitUntil { old.isWaitingForApproval }
        #expect(old.approvalID == nil)
        old.cancel()
    }

    @Test("狀態事件自動前進:待核准時再收到核准,不需手動重新整理")
    func advancesOnStatusEvents() async throws {
        let pairing = FakeRelayPairing()
        pairing.keepsOpen = true
        pairing.statuses = [.pending(verificationCode: "111222", expiresAt: "2026-12-07T10:10:00Z")]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)

        model.begin(try Self.invitation())
        await Self.waitUntil { model.isWaitingForApproval }
        pairing.send(.approved(deviceToken: "tok", appKey: Self.appKey))
        await model.settled()

        #expect(model.phase == .approved)
        #expect(saved.hosts.count == 1)
    }

    @Test("倒數:每秒更新剩餘秒數,只在等核准時跑;到 0 不自己判失敗")
    func countdownTicksWhileWaiting() async throws {
        let pairing = FakeRelayPairing()
        pairing.keepsOpen = true
        let clock = StepClock()
        let expires = ISO8601DateFormatter().string(from: clock.base.addingTimeInterval(3))
        pairing.statuses = [.pending(verificationCode: "123456", expiresAt: expires)]
        let model = Self.model(pairing, clock: clock, sleep: clock.sleep(cancellingAt: 5))

        model.begin(try Self.invitation())
        await Self.waitUntil { model.isWaitingForApproval }
        await model.runCountdown()

        // 第 1~3 輪剩 3、2、1 秒;第 4 輪(已過期)是 0;第 5 次等待被取消。
        #expect(model.remainingSeconds == 0)
        #expect(clock.sleeps == 5)
        #expect(model.isWaitingForApproval)
        model.cancel()
    }

    @Test("沒在等核准時倒數不跑、不等待")
    func countdownDoesNothingWhenNotWaiting() async throws {
        let clock = StepClock()
        let model = Self.model(FakeRelayPairing(), clock: clock, sleep: clock.sleep(cancellingAt: 3))

        await model.runCountdown()

        #expect(clock.sleeps == 0)
        #expect(model.remainingSeconds == nil)
    }

    @Test("結束狀態:被拒絕、過期、主機回報的失敗各是一種說明,不存任何東西")
    func terminalStatuses() async throws {
        let cases: [(RelayPairingStatus, RelayPairingProblem)] = [
            (.denied, .denied),
            (.expired, .expired),
            (.failed(.invalidPairingCode, retryAfterMs: nil), .wrongCode),
            (.failed(.rateLimited, retryAfterMs: 3000), .tooManyAttempts(retryAfterSeconds: 3)),
            (.failed(.noApprovedDevice, retryAfterMs: nil), .noApprovedDevice),
            (.failed(.noApproverAvailable, retryAfterMs: nil), .noApproverAvailable),
            (.failed(.unsupportedVersion, retryAfterMs: nil), .hostCannotPairViaRelay),
            (.failed(.invalidMessage, retryAfterMs: nil), .somethingWentWrong),
            (.failed(.pairingUnavailable, retryAfterMs: nil), .pairingUnavailable),
        ]
        for (status, expected) in cases {
            let pairing = FakeRelayPairing()
            pairing.statuses = [status]
            let saved = Saved()
            let model = Self.model(pairing, saved: saved)

            await model.run(try Self.invitation())

            #expect(model.phase == .problem(expected), "\(status)")
            #expect(saved.hosts.isEmpty)
            #expect(model.savedHost == nil)
        }
    }

    @Test("連線錯誤:裝置已滿、主機不在線、握手失敗各有說明")
    func connectionErrors() async throws {
        let cases: [(any Error, RelayPairingProblem)] = [
            (RelayConnectionError.deviceLimit, .deviceLimit),
            (HostServiceError.unreachable, .hostOffline),
            (RelayPairingError.hostFingerprintMismatch, .wrongHost),
        ]
        for (error, expected) in cases {
            let pairing = FakeRelayPairing()
            pairing.failure = error
            let model = Self.model(pairing)

            await model.run(try Self.invitation())

            #expect(model.phase == .problem(expected), "\(error)")
        }
    }

    @Test("核准但沒帶權杖或 app 金鑰:算沒完成,不存主機")
    func approvedWithoutTokenOrAppKey() async throws {
        let cases: [(String?, String?)] = [(nil, Self.appKey), ("", Self.appKey), ("tok", nil), ("tok", ""), (nil, nil)]
        for (token, appKey) in cases {
            let pairing = FakeRelayPairing()
            pairing.statuses = [.approved(deviceToken: token, appKey: appKey)]
            let saved = Saved()
            let model = Self.model(pairing, saved: saved)

            await model.run(try Self.invitation())

            #expect(model.phase == .problem(.approvalIncomplete))
            #expect(saved.hosts.isEmpty)
        }
    }

    @Test("存不進這支裝置:說明存檔失敗,不當作成功,請主機撤銷剛拿到的權杖")
    func saveFailure() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "tok", appKey: Self.appKey)]
        let saved = Saved()
        saved.error = SaveFailure()
        let model = Self.model(pairing, saved: saved)
        var discarded: [String] = []
        model.unwantedTokenDiscarder = { _, token, _ in discarded.append(token) }

        await model.run(try Self.invitation())

        #expect(model.phase == .problem(.saveFailed))
        #expect(discarded == ["tok"])
        #expect(model.savedHost == nil)
    }

    @Test("串流在結束狀態之前就結束:連線中斷,要重來")
    func streamEndsEarly() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.pending(verificationCode: "123456", expiresAt: "2026-12-07T10:10:00Z")]
        let model = Self.model(pairing)

        await model.run(try Self.invitation())

        #expect(model.phase == .problem(.connectionLost))
    }

    // MARK: - #1046 條件不符時引導

    @Test("QR 沒有中繼欄位:不送配對請求,引導改用 HTTPS 或 SSH")
    func qrWithoutRelayFieldsRedirects() async throws {
        let pairing = FakeRelayPairing()
        let model = Self.model(pairing)

        await model.run(try Self.invitation(relay: false))

        #expect(model.phase == .problem(.qrLacksRelay))
        #expect(pairing.invitations.isEmpty)
    }

    @Test("舊主機沒有純中繼配對能力(握手沒有主機公鑰,或回報 unsupported_version):說明並引導,不卡在握手")
    func oldHostRedirects() async throws {
        let missingKey = FakeRelayPairing()
        missingKey.failure = RelayPairingError.hostPublicKeyMissing
        let first = Self.model(missingKey)
        await first.run(try Self.invitation())
        #expect(first.phase == .problem(.hostCannotPairViaRelay))

        let unsupported = FakeRelayPairing()
        unsupported.statuses = [.failed(.unsupportedVersion, retryAfterMs: nil)]
        let second = Self.model(unsupported)
        await second.run(try Self.invitation())
        #expect(second.phase == .problem(.hostCannotPairViaRelay))
    }

    // MARK: - 入口

    @Test("掃到的內容:不是配對連結繼續掃;是就開始配對;帶中繼欄位的 QR 才會送請求")
    func scanText() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.denied]
        let model = Self.model(pairing)

        #expect(model.scan("https://example.com") == false)
        #expect(model.scan("not a url at all") == false)
        #expect(pairing.invitations.isEmpty)

        let link = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA" + Self.relayFields
        #expect(model.scan(" \(link)\n") == true)
        await model.settled()
        #expect(pairing.invitations.count == 1)
        #expect(model.phase == .problem(.denied))
    }

    @Test("掃到沒有中繼欄位的配對連結:不送請求,說明改用 HTTPS 或 SSH")
    func scanLinkWithoutRelay() async throws {
        let pairing = FakeRelayPairing()
        let model = Self.model(pairing)

        #expect(model.scan("purrdr://pair?address=https%3A%2F%2Fa.example&code=K7QM-2XPA") == true)
        await model.settled()

        #expect(model.phase == .problem(.qrLacksRelay))
        #expect(pairing.invitations.isEmpty)
    }

    @Test("開始配對:立刻進連線中,畫面不會閃過掃描頁")
    func beginShowsConnectingImmediately() async throws {
        let pairing = FakeRelayPairing()
        pairing.keepsOpen = true
        let model = Self.model(pairing)

        model.begin(try Self.invitation())
        #expect(model.phase == .connecting)
        model.cancel()
    }

    @Test("重來:回到掃描前")
    func resetReturnsToIdle() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.denied]
        let model = Self.model(pairing)
        await model.run(try Self.invitation())

        model.reset()

        #expect(model.phase == .idle)
        #expect(model.remainingSeconds == nil)
    }

    @Test("倒數文字:m:ss")
    func clockText() {
        #expect(RelayPairingModel.clockText(seconds: 600) == "10:00")
        #expect(RelayPairingModel.clockText(seconds: 65) == "1:05")
        #expect(RelayPairingModel.clockText(seconds: 0) == "0:00")
        #expect(RelayPairingModel.clockText(seconds: -4) == "0:00")
    }
}
