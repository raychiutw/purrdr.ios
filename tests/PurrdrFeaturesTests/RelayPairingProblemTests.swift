import Foundation
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import Testing

/// 純中繼配對的失敗文案(#1045、#1046):每種原因一則,有標題與步驟;條件不符時引導改用 HTTPS 或 SSH。
@Suite("純中繼配對:失敗文案")
struct RelayPairingProblemTests {
    /// 主機 `failed` 狀態的全部原因。
    static let failures: [RelayPairingFailure] = [
        .invalidPairingCode, .rateLimited, .noApprovedDevice, .noApproverAvailable, .unsupportedVersion, .invalidMessage, .pairingUnavailable,
    ]

    @Test("主機的每種失敗原因對應到一則不同的說明")
    func everyFailureReasonHasItsOwnProblem() {
        let problems = Self.failures.map { RelayPairingProblem(failure: $0, retryAfterMs: 1500) }

        #expect(Set(problems.map(\.headline)).count == Self.failures.count)
        for problem in problems {
            #expect(!problem.headline.isEmpty)
            #expect(!problem.steps.isEmpty)
            #expect(problem.steps.allSatisfy { !$0.isEmpty })
        }
        #expect(RelayPairingProblem(failure: .invalidPairingCode, retryAfterMs: nil) == .wrongCode)
        #expect(RelayPairingProblem(failure: .noApprovedDevice, retryAfterMs: nil) == .noApprovedDevice)
        #expect(RelayPairingProblem(failure: .noApproverAvailable, retryAfterMs: nil) == .noApproverAvailable)
        #expect(RelayPairingProblem(failure: .unsupportedVersion, retryAfterMs: nil) == .hostCannotPairViaRelay)
        #expect(RelayPairingProblem(failure: .pairingUnavailable, retryAfterMs: nil) == .pairingUnavailable)
    }

    @Test("rate_limited 帶等待時間:無條件進位成秒;說明帶出秒數")
    func rateLimitedCarriesWait() {
        #expect(RelayPairingProblem(failure: .rateLimited, retryAfterMs: 1500) == .tooManyAttempts(retryAfterSeconds: 2))
        #expect(RelayPairingProblem(failure: .rateLimited, retryAfterMs: 200) == .tooManyAttempts(retryAfterSeconds: 1))
        #expect(RelayPairingProblem(failure: .rateLimited, retryAfterMs: nil) == .tooManyAttempts(retryAfterSeconds: nil))
        #expect(RelayPairingProblem.tooManyAttempts(retryAfterSeconds: 30).steps.joined().contains("30"))
        #expect(!RelayPairingProblem.tooManyAttempts(retryAfterSeconds: nil).steps.joined().contains("nil"))
    }

    @Test("連線與握手的錯誤各對應到白話說明")
    func errorsMapToProblems() {
        let cases: [(any Error, RelayPairingProblem)] = [
            (RelayPairingError.invitationLacksRelay, .qrLacksRelay),
            (RelayPairingError.hostFingerprintMismatch, .wrongHost),
            (RelayPairingError.hostPublicKeyMissing, .hostCannotPairViaRelay),
            (RelayPairingError.hostPublicKeyInvalid, .somethingWentWrong),
            (RelayPairingError.connectionLost, .connectionLost),
            (RelayPairingError.hostServiceOutdated, .hostServiceOutdated),
            (RelayPairingError.unexpectedMessage, .somethingWentWrong),
            (RelayConnectionError.deviceLimit, .deviceLimit),
            (RelayConnectionError.closed(code: 4429), .connectionLost),
            (RelayConnectionError.pairingInvalid, .pairingInvalid),
            (RelayConnectionError.overloaded, .hostBusy),
            (RelayConnectionError.unsupportedSuite, .appTooOld),
            (RelayConnectionError.handshakeFailed, .connectionLost),
            (HostServiceError.unreachable, .hostOffline),
            (HostServiceError.connectionLost, .connectionLost),
            (CancellationError(), .somethingWentWrong),
        ]
        for (error, expected) in cases {
            #expect(RelayPairingProblem(error: error) == expected, "\(error)")
        }
    }

    @Test("每則說明都有標題與步驟,標題彼此不同(使用者分得出是哪件事)")
    func everyProblemHasDistinctCopy() {
        let all: [RelayPairingProblem] = [
            .wrongCode, .tooManyAttempts(retryAfterSeconds: nil), .noApprovedDevice, .noApproverAvailable, .expired, .denied, .pairingUnavailable,
            .deviceLimit, .hostOffline, .hostBusy, .connectionLost, .appTooOld,
            .pairingInvalid, .qrLacksRelay, .hostCannotPairViaRelay, .hostServiceOutdated, .wrongHost, .approvalIncomplete,
            .saveFailed, .somethingWentWrong,
        ]
        #expect(Set(all.map(\.headline)).count == all.count)
        for problem in all {
            #expect(!problem.headline.isEmpty)
            #expect(!problem.steps.isEmpty)
            #expect(problem.message.hasPrefix(problem.headline))
        }
    }

    @Test("走不通的條件要引導改用 HTTPS 或 SSH;重掃有機會成功的才給「再掃一次」")
    func guidanceFlags() {
        // #1046:手動短碼、QR 沒有中繼欄位、舊主機。
        for problem in [RelayPairingProblem.qrLacksRelay, .hostCannotPairViaRelay] {
            #expect(problem.suggestsOtherMethods)
            #expect(!problem.canScanAgain)
            #expect(problem.steps.joined().contains("HTTPS"))
        }
        // 第一台裝置:指到主機終端機的 purrdr pair,重新掃新的 QR 有機會成功,不必改用其他方式。
        #expect(!RelayPairingProblem.noApprovedDevice.suggestsOtherMethods)
        #expect(RelayPairingProblem.noApprovedDevice.canScanAgain)
        #expect(RelayPairingProblem.noApprovedDevice.steps.joined().contains("purrdr pair --wait"))
        #expect(!RelayPairingProblem.wrongCode.suggestsOtherMethods)
        #expect(RelayPairingProblem.wrongCode.canScanAgain)
        #expect(RelayPairingProblem.expired.canScanAgain)
        #expect(RelayPairingProblem.denied.canScanAgain)
    }

    @Test("不是同一台主機(#1375):只請使用者在對的主機上重新產生 QR code,不說要刪掉重加(重裝有確認流程)")
    func differentHostOnlyAsksForANewQRCode() {
        let steps = RelayPairingProblem.differentHost.steps
        #expect(steps.count == 1)
        #expect(steps.first?.contains("remove") == false)
    }
}
