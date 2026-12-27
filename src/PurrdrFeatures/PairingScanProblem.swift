import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrNotificationContent

/// 掃到的 QR code 為什麼不能用(#1695)。只帶原因,不帶 QR code 的內容(配對碼與金鑰)。
enum PairingScanProblem: Equatable, Sendable {
    /// Purrdr Beta 用的配對 QR code,這個 App 不收(ADR-0035)。
    case betaApp(offersManualEntry: Bool)
    /// 主機沒有 HTTPS 位址,只能用中繼模式配對。
    case relayOnly
    /// 是配對連結,但內容不完整或不合規。
    case unusable
    case notPairingCode

    /// 這個流程能用的 QR code 回 `nil`。
    init?(payload: String, fallback: PairingScanFallback) {
        guard let url = URL(string: payload.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), url.host()?.lowercased() == "pair"
        else { self = .notPairingCode; return }
        let hasAddress = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .contains { $0.name == "address" && $0.value?.isEmpty == false } == true
        guard AppIdentity.current.acceptedLinkSchemes.contains(scheme) else {
            self = scheme == AppIdentity(bundleID: AppIdentity.betaBundleID).urlScheme
                ? .betaApp(offersManualEntry: fallback.offersManualEntry && hasAddress) : .notPairingCode
            return
        }
        let invitation = RelayPairingInvitation(link: url)
        switch fallback {
        case .manualEntry:
            if (try? HostServicePairingLink(url: url)) != nil { return nil }
            self = !hasAddress && invitation?.relay != nil ? .relayOnly : .unusable
        case .close:
            if invitation != nil { return nil }
            self = .unusable
        }
    }

    var text: String {
        switch self {
        case .betaApp(offersManualEntry: true):
            String(localized: "This QR code is for Purrdr Beta. Scan it with Purrdr Beta, or enter the address and pairing code yourself.")
        case .betaApp(offersManualEntry: false):
            String(localized: "This QR code is for Purrdr Beta. Scan it with Purrdr Beta.")
        case .relayOnly:
            String(localized: "This QR code only works with Relay Mode. Go back and choose Relay Mode.")
        case .unusable:
            String(localized: "This pairing QR code can’t be used. Show a new one on your host, then scan it.")
        case .notPairingCode:
            String(localized: "This isn’t a Purrdr pairing QR code.")
        }
    }

    var descriptor: ErrorDescriptor {
        let code = switch self {
        case .betaApp: "beta_app"
        case .relayOnly: "relay_only"
        case .unusable: "unusable"
        case .notPairingCode: "not_pairing_code"
        }
        return ErrorDescriptor(category: "pairing_scan", code: code)
    }
}

/// 掃描畫面目前要說明的原因。同一個 QR code 停在鏡頭前會一直送來,原因沒變就不再回報;採用之後不再處理。
struct PairingScanFeedback: Equatable {
    enum Event: Equatable { case accepted, problem(PairingScanProblem), unchanged }

    private(set) var problem: PairingScanProblem?
    private var isAccepted = false

    mutating func receive(_ payload: String, fallback: PairingScanFallback, onScan: (String) -> Bool) -> Event {
        guard !isAccepted else { return .unchanged }
        if onScan(payload) {
            isAccepted = true
            problem = nil
            return .accepted
        }
        guard let found = PairingScanProblem(payload: payload, fallback: fallback), found != problem else { return .unchanged }
        problem = found
        return .problem(found)
    }
}
