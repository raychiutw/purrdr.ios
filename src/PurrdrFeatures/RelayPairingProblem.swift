import Foundation
import PurrdrCore
import PurrdrHTTPS

/// 純中繼配對(#1045、#1046、purrdr.host ADR-0030)沒成功時,要對使用者說的話。
///
/// 一種原因一則文案:標題一句話加一到兩步「接下來做什麼」,不寫技術名詞、不解釋原理(AGENTS.md「畫面文字給不熟悉技術的人看」)。
/// 英文用 host,繁中用「主機」。`suggestsOtherMethods` 為真時畫面多放「改用 HTTPS 或 SSH 配對」的出口(#1046)。
public enum RelayPairingProblem: Equatable, Sendable {
    /// 操作記錄用的錯誤碼(只有案例名,不含秒數等值)。
    var recordCode: String {
        String(String(describing: self).prefix { $0 != "(" })
    }

    // 主機回報的結束狀態與失敗原因。
    case wrongCode
    case tooManyAttempts(retryAfterSeconds: Int?)
    case noApprovedDevice
    case noApproverAvailable
    case expired
    case denied
    case pairingUnavailable
    // 中繼這一段。
    case deviceLimit
    case quotaExhausted
    case hostOffline
    case hostBusy
    case connectionLost
    case notEnabled
    /// 沒登入:中繼模式要用帳號(QR code 走中繼配對時,#1045)。
    case signInRequired
    case notReady
    case appTooOld
    case pairingInvalid
    // QR 與主機的條件(#1046):不送配對請求,引導改用 HTTPS 或 SSH。
    case manualCodeNeedsQR
    case qrLacksRelay
    case hostCannotPairViaRelay
    // 其他。
    case wrongHost
    case approvalIncomplete
    case saveFailed
    case somethingWentWrong

    /// 主機的 `failed` 狀態。
    public init(failure: RelayPairingFailure, retryAfterMs: Int?) {
        switch failure {
        case .invalidPairingCode: self = .wrongCode
        case .rateLimited: self = .tooManyAttempts(retryAfterSeconds: retryAfterMs.map { max(1, ($0 + 999) / 1000) })
        case .noApprovedDevice: self = .noApprovedDevice
        case .noApproverAvailable: self = .noApproverAvailable
        case .unsupportedVersion: self = .hostCannotPairViaRelay
        case .invalidMessage: self = .somethingWentWrong
        case .pairingUnavailable: self = .pairingUnavailable
        }
    }

    /// 配對串流丟出的錯誤。
    public init(error: any Error) {
        if let error = error as? RelayPairingError {
            self = Self.problem(for: error)
        } else if let error = error as? RelayConnectionError {
            self = Self.problem(for: error)
        } else if let error = error as? HostServiceError {
            self = Self.problem(for: error)
        } else if let error = error as? RelayEndpointError, error == .notProvisioned {
            self = .notReady
        } else {
            self = .somethingWentWrong
        }
    }

    private static func problem(for error: RelayPairingError) -> RelayPairingProblem {
        switch error {
        case .relayNotEnabled: return .notEnabled
        case .invitationLacksRelay: return .qrLacksRelay
        case .hostFingerprintMismatch: return .wrongHost
        // 主機沒給公鑰:舊版主機服務,不會純中繼配對。
        case .hostPublicKeyMissing: return .hostCannotPairViaRelay
        case .hostPublicKeyInvalid, .unexpectedMessage: return .somethingWentWrong
        case .connectionLost: return .connectionLost
        }
    }

    private static func problem(for error: RelayConnectionError) -> RelayPairingProblem {
        if error.isQuotaExhausted { return .quotaExhausted }
        switch error {
        case .deviceLimit: return .deviceLimit
        case .notEnabled: return .notEnabled
        case .pairingInvalid: return .pairingInvalid
        case .overloaded: return .hostBusy
        case .unsupportedSuite, .unsupportedResumeVersion: return .appTooOld
        case .handshakeFailed, .closed, .quotaExhausted: return .connectionLost
        }
    }

    private static func problem(for error: HostServiceError) -> RelayPairingProblem {
        switch error {
        case .unreachable, .hostNotFound, .notOnTailnet: return .hostOffline
        case .connectionLost: return .connectionLost
        default: return .somethingWentWrong
        }
    }

    /// 要不要多放「改用 HTTPS 或 SSH 配對」(#1046):這條路現在走不通,或要等很久。
    public var suggestsOtherMethods: Bool {
        switch self {
        case .manualCodeNeedsQR, .qrLacksRelay, .hostCannotPairViaRelay, .notEnabled, .signInRequired, .notReady, .quotaExhausted,
             .noApprovedDevice, .noApproverAvailable:
            return true
        default:
            return false
        }
    }

    /// 重新掃一次 QR code 有機會成功。
    public var canScanAgain: Bool {
        switch self {
        case .manualCodeNeedsQR, .qrLacksRelay, .hostCannotPairViaRelay, .notEnabled, .signInRequired, .appTooOld, .quotaExhausted,
             .noApprovedDevice:
            return false
        default:
            return true
        }
    }

    /// 一句話標題。
    public var headline: String {
        switch self {
        case .wrongCode: return String(localized: "That code didn’t work")
        case .tooManyAttempts: return String(localized: "Too many tries")
        case .noApprovedDevice: return String(localized: "This host has no device to approve yet")
        case .noApproverAvailable: return String(localized: "No device on this host can approve yet")
        case .expired: return String(localized: "Time ran out")
        case .denied: return String(localized: "The request was declined")
        case .pairingUnavailable: return String(localized: "The host can’t pair right now")
        case .deviceLimit: return String(localized: "This host already has 3 devices connected")
        case .quotaExhausted: return String(localized: "Relay Mode is paused for today")
        case .hostOffline: return String(localized: "The host isn’t online")
        case .hostBusy: return String(localized: "The host is busy")
        case .connectionLost: return String(localized: "The connection dropped")
        case .notEnabled: return String(localized: "Relay Mode isn’t turned on for your account")
        case .signInRequired: return String(localized: "Sign in to use Relay Mode")
        case .notReady: return String(localized: "Relay Mode isn’t ready yet")
        case .appTooOld: return String(localized: "Purrdr is too old to pair with this host")
        case .pairingInvalid: return String(localized: "This QR code is no longer valid")
        case .manualCodeNeedsQR: return String(localized: "Relay Mode needs the QR code")
        case .qrLacksRelay: return String(localized: "This QR code doesn’t work with Relay Mode")
        case .hostCannotPairViaRelay: return String(localized: "This host can’t pair through Relay Mode yet")
        case .wrongHost: return String(localized: "This QR code doesn’t match the host")
        case .approvalIncomplete: return String(localized: "Approved, but the pairing didn’t finish")
        case .saveFailed: return String(localized: "Couldn’t save this host on this device")
        case .somethingWentWrong: return String(localized: "Something went wrong")
        }
    }

    /// 接下來做什麼,一步一句。
    public var steps: [String] {
        switch self {
        case .wrongCode:
            return [String(localized: "Check the code on the host, or scan the QR code again.")]
        case .tooManyAttempts(let seconds):
            if let seconds, seconds >= 2 {
                return [String(localized: "Wait \(seconds) seconds, then scan the QR code again.")]
            }
            return [String(localized: "Wait a moment, then scan the QR code again.")]
        case .noApprovedDevice:
            return [
                String(localized: "First pair one device with this host using HTTPS or SSH."),
                String(localized: "After that, you can add more devices this way."),
            ]
        case .noApproverAvailable:
            return [
                String(localized: "On the host, create a new pairing code. Don’t choose read-only."),
                String(localized: "Then scan the new QR code."),
                String(localized: "Or pair this phone with SSH instead."),
            ]
        case .expired:
            return [String(localized: "Nobody approved this device in time."), String(localized: "Scan the QR code again to start over.")]
        case .denied:
            return [String(localized: "A device you already use said no."), String(localized: "If this is your device, scan the QR code again.")]
        case .pairingUnavailable:
            return [String(localized: "Make sure the Purrdr host service is running on it, then try again.")]
        case .deviceLimit:
            return [String(localized: "Disconnect Purrdr on another device, then scan the QR code again.")]
        case .quotaExhausted:
            return [String(localized: "It comes back at 0:00 UTC."), String(localized: "To pair now, use HTTPS or SSH instead.")]
        case .hostOffline:
            return [
                String(localized: "Make sure the host is awake and connected to the internet."),
                String(localized: "Then scan the QR code again."),
            ]
        case .hostBusy:
            return [String(localized: "Try again in a moment.")]
        case .connectionLost:
            return [String(localized: "Scan the QR code again to start over.")]
        case .notEnabled:
            return [String(localized: "Pair with HTTPS or SSH instead.")]
        case .signInRequired:
            return [
                String(localized: "This QR code pairs through Relay Mode, which needs your account."),
                String(localized: "Sign in, then scan the QR code again."),
                String(localized: "Or pair with HTTPS or SSH instead."),
            ]
        case .notReady:
            return [String(localized: "Please try again later."), String(localized: "Or pair with HTTPS or SSH instead.")]
        case .appTooOld:
            return [String(localized: "Update Purrdr, then try again.")]
        case .pairingInvalid:
            return [String(localized: "Create a new QR code on the host, then scan it again.")]
        case .manualCodeNeedsQR:
            return [
                String(localized: "A code typed by hand can’t be used with Relay Mode."),
                String(localized: "Pair with HTTPS or SSH instead."),
            ]
        case .qrLacksRelay:
            return [String(localized: "Pair with HTTPS or SSH instead.")]
        case .hostCannotPairViaRelay:
            return [
                String(localized: "Update the Purrdr host service on the host, then try again."),
                String(localized: "Or pair with HTTPS or SSH instead."),
            ]
        case .wrongHost:
            return [String(localized: "Create a new QR code on the host you want to add, then scan it again.")]
        case .approvalIncomplete:
            return [String(localized: "Scan the QR code again to start over.")]
        case .saveFailed:
            return [String(localized: "Scan the QR code again to try once more.")]
        case .somethingWentWrong:
            return [
                String(localized: "Scan the QR code again."),
                String(localized: "If it keeps failing, update Purrdr and the host service."),
            ]
        }
    }

    /// 標題加步驟,給 VoiceOver 與一句話顯示。
    public var message: String { ([headline] + steps).joined(separator: " ") }
}
