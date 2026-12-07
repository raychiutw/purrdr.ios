import Foundation
import PurrdrCore

/// 分段連線診斷(#898):連不上主機時,說明是哪一段出問題、下一步做什麼。
///
/// 純函式:輸入連線方式與錯誤,輸出每段狀態、headline、步驟與原始原因。
/// 主機錯誤畫面與新增主機引導的失敗提醒共用它,兩處說法一致。
/// 段落由手機往主機排:失敗那段前面視為正常、後面還沒走到所以未知;認不得的錯誤全部未知。
/// 畫面文字給不熟悉技術的人看:只說動作與結果,技術細節放進 `rawReason`(進階資訊)。
/// 手機端沒有可靠的「沒網路」訊號(錯誤型別看不出來),所以手機這一段不會被判成失敗。
package struct ConnectionDiagnosis: Equatable, Sendable {
    package struct Segment: Equatable, Sendable {
        package enum Kind: Equatable, Sendable { case phone, network, signIn, link, relay, relayHost, purrdr, agents }
        package enum Status: Equatable, Sendable { case ok, failed, unknown }

        package var kind: Kind
        package var status: Status

        /// 畫面上的段落名稱。
        package var title: String {
            switch kind {
            case .phone: String(localized: "This iPhone")
            case .network: String(localized: "Connection to the computer")
            case .signIn: String(localized: "Signing in to the computer")
            case .link: String(localized: "Purrdr’s link to the computer")
            case .relay: String(localized: "Purrdr’s relay service")
            case .relayHost: String(localized: "The computer on the relay")
            case .purrdr: String(localized: "Purrdr on the computer")
            case .agents: String(localized: "Your coding agents")
            }
        }
    }

    /// 一個下一步(一步一句);有指令時可直接拷貝到主機上執行。
    package struct Step: Equatable, Sendable {
        package var text: String
        package var command: String?

        init(_ text: String, command: String? = nil) {
            self.text = text
            self.command = command
        }
    }

    package var segments: [Segment]
    package var headline: String
    package var steps: [Step]
    /// 原始原因(錯誤型別、結束碼、主機的輸出):只放進預設收合的進階資訊。
    package var rawReason: String?

    package var failedSegment: Segment? { segments.first { $0.status == .failed } }

    /// - Parameters:
    ///   - method: 連線方式;`nil` 時用兩種方式都適用的說法(當作 SSH 的段落)。
    ///   - host: SSH 主機的位址;用來判斷是不是在外面連(`isOutside(host:)`),不知道就當作不是。
    package init(method: HostConfiguration.ConnectionMethod?, host: String? = nil, error: any Error) {
        let outside = host.map(Self.isOutside(host:)) ?? false
        let finding = Self.finding(for: error, method: method, outside: outside)
        let kinds = Self.kinds(for: method)
        segments = kinds.enumerated().map { position, kind in
            guard let failed = finding.kind, let index = kinds.firstIndex(of: failed) else {
                return Segment(kind: kind, status: .unknown)
            }
            return Segment(kind: kind, status: position < index ? .ok : position == index ? .failed : .unknown)
        }
        headline = finding.headline
        steps = finding.steps
        rawReason = Self.rawReason(for: error)
    }

    /// 段落順序;HTTPS 沒有登入這一段,換成 Purrdr 自己的連結。
    private static func kinds(for method: HostConfiguration.ConnectionMethod?) -> [Segment.Kind] {
        if method == .relay { return [.phone, .network, .relay, .relayHost, .purrdr, .agents] }
        return [.phone, .network, method == .https ? .link : .signIn, .purrdr, .agents]
    }

    private struct Finding {
        var kind: Segment.Kind?
        var headline: String
        var steps: [Step]
    }

    /// 唯一一處依錯誤分支:哪一段出問題、headline 與步驟。
    private static func finding(for error: any Error, method: HostConfiguration.ConnectionMethod?, outside: Bool) -> Finding {
        if let relay = relayFinding(for: error, method: method) { return relay }
        switch error {
        case SSHConnectionError.hostNotFound, SSHConnectionError.timedOut, SSHConnectionError.unreachable,
             SSHConnectionError.channelRejected, SSHConnectionError.tailscaleCheckCancelled,
             SSHConnectionError.tailscaleCheckTimedOut, HostServiceError.notOnTailnet, HostServiceError.hostNotFound:
            return unreachable(method, outside: outside)
        case HostServiceError.unreachable where method != .https:
            return unreachable(method, outside: outside)
        case SSHConnectionError.connectionLost, HostServiceError.connectionLost:
            // 中途斷線不能斷定是哪一段:保守地歸網路,說「連線中斷」。
            return Finding(
                kind: .network, headline: String(localized: "The connection dropped"),
                steps: [Step(String(localized: "Try again."))] + reachSteps(method, outside: outside))
        case SSHConnectionError.connectionRefused:
            // 對方通常是沒開讓其他裝置連進來的功能,不是登入被拒。
            return Finding(
                kind: .network, headline: String(localized: "The computer isn’t accepting connections"),
                steps: [
                    Step(String(localized: "On the computer, turn on the setting that lets other devices connect.")),
                    Step(String(localized: "Come back here and try again.")),
                ])
        case SSHConnectionError.authenticationFailed,
             SSHConnectionError.authenticationMethodNotAccepted, SSHConnectionError.hostKeyChanged,
             SSHConnectionError.hostKeyUnverified:
            return Finding(
                kind: .signIn, headline: String(localized: "The computer didn’t let you in"),
                steps: [Step(String(localized: "Open this computer in Hosts and check how you sign in."))])
        case HostServiceError.unreachable, HostServiceError.notHostService:
            return Finding(
                kind: .link, headline: String(localized: "The computer didn’t answer"),
                steps: [
                    Step(String(localized: "On the computer, run this to see where Purrdr is:"), command: "purrdr status"),
                    Step(String(localized: "Enter what it shows in this computer’s settings.")),
                ])
        case HostServiceError.hostServiceNotRunning:
            return Finding(
                kind: .purrdr, headline: String(localized: "Purrdr isn’t running on the computer"),
                steps: [
                    Step(String(localized: "On the computer, run this and follow what it says:"), command: "purrdr status"),
                    Step(String(localized: "Come back here and try again.")),
                ])
        case HostServiceBridgeError.notInstalled:
            return Finding(
                kind: .purrdr, headline: String(localized: "Purrdr isn’t installed on the computer"),
                steps: [Step(String(localized: "In Hosts, open this computer and tap Install or Update the Host Service."))])
        case HostServiceBridgeError.updateRequired:
            return Finding(
                kind: .purrdr, headline: String(localized: "Purrdr on the computer is out of date"),
                steps: [Step(String(localized: "On the computer, run this:"), command: "purrdr-host-service update")])
        case is HostServiceBridgeError:
            return purrdrNotAnswering
        case is HostProbeError, HostServiceError.herdrUnavailable, HostServiceError.herdrCapabilityMissing:
            return Finding(
                kind: .agents, headline: String(localized: "Your coding agents aren’t ready on the computer"),
                steps: [Step(String(localized: "Open your coding agents on the computer, then try again."))])
        case is HostServiceError:
            return purrdrNotAnswering
        default:
            return Finding(
                kind: nil, headline: String(localized: "Can’t connect to the computer"),
                steps: reachSteps(method, outside: outside))
        }
    }

    /// 中繼模式(#980):手機 → 網路 → 中繼服務(憑證、連線)→ 電腦在不在線上 → 電腦上的 Purrdr。
    /// 中繼的錯誤(任何連線方式都一樣說),或連線方式是中繼時的連線錯誤;其他錯誤交給一般規則。
    private static func relayFinding(for error: any Error, method: HostConfiguration.ConnectionMethod?) -> Finding? {
        if let relay = error as? RelayConnectionError { return relayLimitFinding(relay) }
        guard method == .relay else { return nil }
        switch error {
        case HostServiceError.unreachable, HostServiceError.hostNotFound, HostServiceError.notOnTailnet:
            return Finding(
                kind: .relayHost, headline: String(localized: "The computer isn’t online"),
                steps: [
                    Step(String(localized: "Make sure the computer is awake and connected to the internet.")),
                    Step(String(localized: "On the computer, run this to check Purrdr:"), command: "purrdr status"),
                ])
        case HostServiceError.connectionLost, SSHConnectionError.connectionLost:
            return Finding(
                kind: .network, headline: String(localized: "The connection dropped"),
                steps: [Step(String(localized: "Try again.")), Step(String(localized: "Check this iPhone’s internet connection."))])
        default:
            return nil
        }
    }

    private static func relayLimitFinding(_ error: RelayConnectionError) -> Finding {
        if error.isQuotaExhausted {
            return Finding(
                kind: .relay, headline: String(localized: "Relay Mode is paused for today"),
                steps: [
                    Step(String(localized: "It comes back at 0:00 UTC.")),
                    Step(String(localized: "To connect now, open this computer’s settings in Hosts and choose another way to connect.")),
                ])
        }
        switch error {
        case .deviceLimit:
            return Finding(
                kind: .relay, headline: String(localized: "This computer already has 3 devices connected"),
                steps: [
                    Step(String(localized: "Disconnect Purrdr on another device, then try again.")),
                    Step(String(localized: "Or open this computer’s settings in Hosts and choose another way to connect.")),
                ])
        case .notEnabled:
            return Finding(
                kind: .relay, headline: String(localized: "Relay Mode isn’t turned on for your account"),
                steps: [Step(String(localized: "Open this computer’s settings in Hosts and choose another way to connect."))])
        case .pairingInvalid:
            return Finding(
                kind: .relay, headline: String(localized: "Relay Mode needs to be set up again"),
                steps: [Step(String(localized: "Open this computer’s settings in Hosts and choose another way to connect."))])
        case .overloaded:
            return Finding(
                kind: .relayHost, headline: String(localized: "The computer is busy"),
                steps: [Step(String(localized: "Try again in a moment."))])
        case .unsupportedSuite, .unsupportedResumeVersion:
            return Finding(
                kind: .relay, headline: String(localized: "Purrdr is too old for Relay Mode with this computer"),
                steps: [Step(String(localized: "Update Purrdr, then try again."))])
        case .handshakeFailed, .quotaExhausted, .closed:
            return Finding(
                kind: .relay, headline: String(localized: "Can’t connect to the relay service"),
                steps: [
                    Step(String(localized: "Try again.")),
                    Step(String(localized: "If it keeps failing, check this computer is the one you added in Hosts.")),
                ])
        }
    }

    private static var purrdrNotAnswering: Finding {
        Finding(
            kind: .purrdr, headline: String(localized: "Purrdr on the computer isn’t answering"),
            steps: [Step(String(localized: "On the computer, run this to check Purrdr:"), command: "purrdr status")])
    }

    private static func unreachable(_ method: HostConfiguration.ConnectionMethod?, outside: Bool) -> Finding {
        Finding(kind: .network, headline: String(localized: "Can’t reach the computer"), steps: reachSteps(method, outside: outside))
    }

    /// 位址看起來是在外面連(對外 IP 或網域):不是私有網段、`.local`、單一名稱,也不是 Tailscale。
    /// 判斷不準時偏向「不是」,維持原本同一個網路的說法。
    /// IPv6:ULA(fc00::/7)與 link-local(fe80::/10)是內網;其餘 IPv6 判斷不準,也視為不是。
    package static func isOutside(host: String) -> Bool {
        let name = host.trimmingCharacters(in: .whitespaces).lowercased()
        let internalSuffixes = [".local", ".lan", ".home", ".internal", ".corp", ".ts.net"]
        guard !name.isEmpty, name != "localhost", !name.contains(":"), name.contains("."),
              !internalSuffixes.contains(where: name.hasSuffix) else { return false }
        let octets = name.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard octets.count == 4, name.split(separator: ".").count == 4 else { return true }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (192, 168), (169, 254), (172, 16...31), (100, 64...127): return false
        default: return true
        }
    }

    private static func reachSteps(_ method: HostConfiguration.ConnectionMethod?, outside: Bool = false) -> [Step] {
        let awake = Step(String(localized: "Make sure the computer is awake."))
        if method == .relay { return [Step(String(localized: "Check this iPhone’s internet connection.")), awake] }
        if method == .openSSH {
            if outside {
                return [awake, Step(String(localized: "Set up your router first so connections from outside can reach this host."))]
            }
            return [awake, Step(String(localized: "Make sure this iPhone is on the same network as the computer."))]
        }
        return [
            Step(String(localized: "Turn on Tailscale on this iPhone.")), awake,
            Step(String(localized: "On the computer, run this to check Tailscale is on:"), command: "tailscale status"),
        ]
    }

    private static func rawReason(for error: any Error) -> String? {
        if let details = HostErrorText.details(for: error) { return details }
        if case HostServiceBridgeError.failed(let code, let message) = error { return "exit \(code): \(message)" }
        return "\(type(of: error)): \(error)"
    }
}
