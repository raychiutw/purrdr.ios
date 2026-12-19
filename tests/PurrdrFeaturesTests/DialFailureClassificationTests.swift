import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// `DialFailure.classify` 要和備援現有的 `FailoverClassifier` 一致(#1496):`nil`(要使用者處理、不計次不換組)就是 `.actionRequired`。
/// #1495 刪除 `FailoverClassifier` 時,這個對照測試跟著改成直接斷言 `DialFailure`。
@Suite("撥號失敗分類與備援現有分類一致")
struct DialFailureClassificationTests {
    private static let pin = HostKeyFingerprint(rawPublicKey: Data(repeating: 1, count: 32))
    private static let other = HostKeyFingerprint(rawPublicKey: Data(repeating: 2, count: 32))
    private static let now = Date(timeIntervalSince1970: 1_000_000)

    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var error: any Error
        var expected: DialFailure
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        Case(name: "hostIdentityChanged", error: HostServiceError.hostIdentityChanged(presented: other, pinned: pin), expected: .identityMismatch),
        Case(name: "hostIdentityMissing", error: HostServiceError.hostIdentityMissing(pinned: pin), expected: .identityMismatch),
        Case(name: "hostIdentityInvalid", error: HostServiceError.hostIdentityInvalid, expected: .identityMismatch),
        Case(name: "ssh hostKeyChanged", error: SSHConnectionError.hostKeyChanged(presented: other, pinned: pin), expected: .identityMismatch),
        Case(name: "notPaired", error: HostServiceError.notPaired, expected: .needsPairing),
        Case(name: "deviceTokenInvalid", error: HostServiceError.deviceTokenInvalid, expected: .needsPairing),
        Case(name: "deviceTokenRevoked", error: HostServiceError.deviceTokenRevoked, expected: .needsPairing),
        Case(name: "devicePendingApproval", error: HostServiceError.devicePendingApproval, expected: .actionRequired),
        Case(name: "pairingCodeInvalid", error: HostServiceError.pairingCodeInvalid, expected: .actionRequired),
        Case(name: "pairingCodeExpired", error: HostServiceError.pairingCodeExpired, expected: .actionRequired),
        Case(name: "protocolVersionUnsupported", error: HostServiceError.protocolVersionUnsupported(supported: []), expected: .actionRequired),
        Case(name: "hostServiceUpdateRequired", error: HostServiceError.hostServiceUpdateRequired(.agentObserver, installedVersion: nil), expected: .actionRequired),
        Case(name: "herdrUnavailable", error: HostServiceError.herdrUnavailable, expected: .actionRequired),
        Case(name: "readOnlyDevice", error: HostServiceError.readOnlyDevice, expected: .actionRequired),
        Case(name: "paneChanged", error: HostServiceError.paneChanged, expected: .actionRequired),
        Case(name: "queueFull", error: HostServiceError.queueFull, expected: .actionRequired),
        Case(name: "ssh hostKeyUnverified", error: SSHConnectionError.hostKeyUnverified(presented: pin), expected: .actionRequired),
        Case(name: "ssh tailscaleCheckCancelled", error: SSHConnectionError.tailscaleCheckCancelled, expected: .actionRequired),
        Case(name: "relay unsupportedSuite", error: RelayConnectionError.unsupportedSuite, expected: .actionRequired),
        Case(name: "relay unsupportedResumeVersion", error: RelayConnectionError.unsupportedResumeVersion, expected: .actionRequired),
        Case(name: "herdr error", error: HerdrError.herdr(code: "x", message: "y"), expected: .actionRequired),
        Case(name: "relay deviceLimit", error: RelayConnectionError.deviceLimit, expected: .relayLimit(retryAfter: .seconds(300))),
        Case(name: "unreachable", error: HostServiceError.unreachable, expected: .unreachable),
        Case(name: "connectionLost", error: HostServiceError.connectionLost, expected: .unreachable),
        Case(name: "relay closed", error: RelayConnectionError.closed(code: 1006), expected: .unreachable),
        Case(name: "relay pairingInvalid", error: RelayConnectionError.pairingInvalid, expected: .unreachable),
        Case(name: "relay handshakeFailed", error: RelayConnectionError.handshakeFailed, expected: .unreachable),
        Case(name: "未知錯誤", error: URLError(.timedOut), expected: .unreachable),
    ]

    @Test("每個錯誤的撥號失敗種類", arguments: cases)
    func classification(_ item: Case) {
        #expect(DialFailure.classify(item.error) == item.expected)
    }

    @Test("與 FailoverClassifier 逐一一致", arguments: cases)
    func matchesFailoverClassifier(_ item: Case) {
        let old = FailoverClassifier.failure(of: item.error, now: Self.now)
        switch (old, DialFailure.classify(item.error)) {
        case (nil, .actionRequired): break
        case (.identityMismatch?, .identityMismatch): break
        case (.needsPairing?, .needsPairing): break
        case (.connectFailed?, .unreachable): break
        case (.relayLimit(let until)?, .relayLimit(let after)):
            #expect(until == Self.now.addingTimeInterval(TimeInterval(after.components.seconds)))
        default: Issue.record("不一致: \(item.name) 舊 \(String(describing: old)) 新 \(DialFailure.classify(item.error))")
        }
    }
}
