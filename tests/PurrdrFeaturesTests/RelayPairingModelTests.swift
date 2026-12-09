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

/// 純中繼配對的狀態機(#1045、#1046):只對開通的會員開始;待核准顯示驗證碼與倒數;核准後存權杖與中繼主機;條件不符不送配對請求。
@MainActor
@Suite("純中繼配對:畫面 model")
struct RelayPairingModelTests {
    static let keyHash = String(repeating: "ab", count: 32)
    static let fingerprint = String(repeating: "cd", count: 32)

    static func invitation(relay: Bool = true) throws -> RelayPairingInvitation {
        var link = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA"
        if relay { link += "&relay_key_hash=\(keyHash)&host_fingerprint=\(fingerprint)" }
        let url = try #require(URL(string: link))
        return try #require(RelayPairingInvitation(link: url))
    }

    final class Saved {
        var hosts: [(host: HostConfiguration, token: String)] = []
        var error: (any Error)?
    }

    struct SaveFailure: Error {}

    static func model(
        _ pairing: FakeRelayPairing, saved: Saved = Saved(), available: Bool = true, clock: StepClock = StepClock(), sleep: Sleep? = nil
    ) -> RelayPairingModel {
        RelayPairingModel(
            isAvailable: { available }, deviceName: "Ray 的 iPhone",
            pair: { invitation, name, onKey in pairing.pair(invitation, name, onKey) },
            saveHost: { host, token in
                if let error = saved.error { throw error }
                saved.hosts.append((host, token))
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
        pairing.statuses = [.pending(verificationCode: "123456", expiresAt: expires), .approved(deviceToken: "purrdr_dt_abc")]
        let saved = RelayPairingModelTests.Saved()
        let model = Self.model(pairing, saved: saved, clock: clock)

        await model.run(try Self.invitation())

        #expect(model.phase == .approved)
        #expect(pairing.deviceNames == ["Ray 的 iPhone"])
        let entry = try #require(saved.hosts.first)
        #expect(entry.token == "purrdr_dt_abc")
        guard case .relay(let address) = entry.host.connection else {
            Issue.record("存下的不是中繼主機")
            return
        }
        #expect(address.keyHash == Self.keyHash)
        #expect(address.hostPublicKey == String(repeating: "ab", count: 32))
        #expect(entry.host.name == "studio.example.ts.net")
        #expect(model.savedHost?.id == entry.host.id)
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

    @Test("狀態事件自動前進:待核准時再收到核准,不需手動重新整理")
    func advancesOnStatusEvents() async throws {
        let pairing = FakeRelayPairing()
        pairing.keepsOpen = true
        pairing.statuses = [.pending(verificationCode: "111222", expiresAt: "2026-12-07T10:10:00Z")]
        let saved = Saved()
        let model = Self.model(pairing, saved: saved)

        model.begin(try Self.invitation())
        await Self.waitUntil { model.isWaitingForApproval }
        pairing.send(.approved(deviceToken: "tok"))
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

    @Test("連線錯誤:裝置已滿、額度用完、主機不在線、握手失敗各有說明")
    func connectionErrors() async throws {
        let cases: [(any Error, RelayPairingProblem)] = [
            (RelayConnectionError.deviceLimit, .deviceLimit),
            (RelayConnectionError.quotaExhausted, .quotaExhausted),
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

    @Test("會員沒開通(或未登入):不開始、不送配對請求")
    func unavailableDoesNotStart() async throws {
        let pairing = FakeRelayPairing()
        let model = Self.model(pairing, available: false)

        #expect(!model.isOffered)
        await model.run(try Self.invitation())

        #expect(model.phase == .problem(.notEnabled))
        #expect(pairing.invitations.isEmpty)
    }

    @Test("核准但沒帶權杖:算沒完成,不存主機")
    func approvedWithoutToken() async throws {
        for token in [nil, ""] as [String?] {
            let pairing = FakeRelayPairing()
            pairing.statuses = [.approved(deviceToken: token)]
            let saved = Saved()
            let model = Self.model(pairing, saved: saved)

            await model.run(try Self.invitation())

            #expect(model.phase == .problem(.approvalIncomplete))
            #expect(saved.hosts.isEmpty)
        }
    }

    @Test("存不進這支裝置:說明存檔失敗,不當作成功")
    func saveFailure() async throws {
        let pairing = FakeRelayPairing()
        pairing.statuses = [.approved(deviceToken: "tok")]
        let saved = Saved()
        saved.error = SaveFailure()
        let model = Self.model(pairing, saved: saved)

        await model.run(try Self.invitation())

        #expect(model.phase == .problem(.saveFailed))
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

    @Test("手動輸入短碼:不送配對請求,引導改用 HTTPS 或 SSH")
    func manualCodeRedirects() {
        let pairing = FakeRelayPairing()
        let model = Self.model(pairing)

        model.useManualCode()

        #expect(model.phase == .problem(.manualCodeNeedsQR))
        #expect(pairing.invitations.isEmpty)
        if case .problem(let problem) = model.phase {
            #expect(problem.suggestsOtherMethods)
        }
    }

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

        let link = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA&relay_key_hash=\(Self.keyHash)&host_fingerprint=\(Self.fingerprint)"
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

    @Test("開始配對:立刻進連線中,畫面不會閃過掃描頁;不可用時維持原狀")
    func beginShowsConnectingImmediately() async throws {
        let pairing = FakeRelayPairing()
        pairing.keepsOpen = true
        let model = Self.model(pairing)

        model.begin(try Self.invitation())
        #expect(model.phase == .connecting)
        model.cancel()

        let blocked = Self.model(FakeRelayPairing(), available: false)
        blocked.begin(try Self.invitation())
        #expect(blocked.phase == .idle)
        blocked.cancel()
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
