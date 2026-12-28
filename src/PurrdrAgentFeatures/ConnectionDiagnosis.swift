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
            case .network: String(localized: "Connection to the host")
            case .signIn: String(localized: "Signing in to the host")
            case .link: String(localized: "Purrdr’s link to the host")
            case .relay: String(localized: "Purrdr’s relay service")
            case .relayHost: String(localized: "The host on the relay")
            case .purrdr: String(localized: "Purrdr on the host")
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
    ///   - host: 主機的位址;用來判斷能在哪裡用(`HostReach`),不知道就當作不是在外面連。
    package init(method: HostConfiguration.ConnectionMethod?, host: String? = nil, error: any Error) {
        let finding = Self.finding(for: error, method: method, reach: host.flatMap(HostReach.init(host:)))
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
    private static func finding(for error: any Error, method: HostConfiguration.ConnectionMethod?, reach: HostReach?) -> Finding {
        if let relay = relayFinding(for: error, method: method) { return relay }
        switch error {
        case SSHConnectionError.hostNotFound, SSHConnectionError.timedOut, SSHConnectionError.unreachable,
             SSHConnectionError.channelRejected, SSHConnectionError.tailscaleCheckCancelled,
             SSHConnectionError.tailscaleCheckTimedOut, HostServiceError.notOnTailnet, HostServiceError.hostNotFound:
            return unreachable(method, reach: reach)
        case HostServiceError.unreachable where method != .https || reach == .sameNetwork:
            return unreachable(method, reach: reach)
        case SSHConnectionError.connectionLost, HostServiceError.connectionLost:
            // 中途斷線不能斷定是哪一段:保守地歸網路,說「連線中斷」。
            return Finding(
                kind: .network, headline: String(localized: "The connection dropped"),
                steps: [Step(String(localized: "Try again."))] + reachSteps(method, reach: reach))
        case SSHConnectionError.connectionRefused:
            // 對方通常是沒開讓其他裝置連進來的功能,不是登入被拒。
            return Finding(
                kind: .network, headline: String(localized: "The host isn’t accepting connections"),
                steps: [
                    Step(String(localized: "On the host, turn on the setting that lets other devices connect.")),
                    Step(String(localized: "Come back here and try again.")),
                ])
        case SSHConnectionError.authenticationFailed,
             SSHConnectionError.authenticationMethodNotAccepted, SSHConnectionError.hostKeyChanged,
             SSHConnectionError.hostKeyUnverified:
            return Finding(
                kind: .signIn, headline: String(localized: "The host didn’t let you in"),
                steps: [Step(String(localized: "Open this host in Settings > Hosts and check how you sign in."))])
        case HostServiceError.unreachable, HostServiceError.notHostService:
            return Finding(
                kind: .link, headline: String(localized: "The host didn’t answer"),
                steps: [
                    Step(String(localized: "On the host, run this to see where Purrdr is:"), command: "purrdr status"),
                    Step(String(localized: "Enter what it shows in this host’s settings.")),
                ])
        case HostServiceError.hostServiceNotRunning:
            return Finding(
                kind: .purrdr, headline: String(localized: "Purrdr isn’t running on the host"),
                steps: [
                    Step(String(localized: "On the host, run this and follow what it says:"), command: "purrdr status"),
                    Step(String(localized: "Come back here and try again.")),
                ])
        case HostServiceBridgeError.notInstalled:
            return Finding(
                kind: .purrdr, headline: String(localized: "Purrdr isn’t installed on the host"),
                steps: [Step(String(localized: "In Settings > Hosts, open this host and tap Install or Update the Host Service."))])
        case HostServiceBridgeError.updateRequired:
            return Finding(
                kind: .purrdr, headline: String(localized: "Purrdr on the host is out of date"),
                steps: [Step(String(localized: "On the host, run this:"), command: "purrdr-host-service update")])
        case is HostServiceBridgeError:
            return purrdrNotAnswering
        // 連得上、只是 herdr 還沒準備好(#1580):不叫人打開 coding agent。
        case HostServiceError.herdrUnavailable(let reason):
            return herdrNotReady(reason)
        case HostProbeError.serverNotRunning:
            return herdrNotReady(.notRunning)
        case is HostProbeError, HostServiceError.herdrCapabilityMissing:
            return Finding(
                kind: .agents, headline: String(localized: "Your coding agents aren’t ready on the host"),
                steps: [Step(String(localized: "Open your coding agents on the host, then try again."))])
        case let error as HostPairingError:
            return pairingFinding(error, method: method)
        case let error as HostServiceError:
            return identityFinding(for: error, method: method) ?? purrdrNotAnswering
        default:
            return Finding(
                kind: nil, headline: String(localized: "Can’t connect to the host"),
                steps: reachSteps(method, reach: reach))
        }
    }

    /// 這個畫面不出現技術詞(見 `ConnectionDiagnosisTests`);詳情在主機頁。
    private static func herdrNotReady(_ reason: HerdrUnreadiness) -> Finding {
        let headline = switch reason {
        case .notInstalled: String(localized: "The host isn’t set up yet")
        case .notRunning: String(localized: "The host isn’t started yet")
        case .undetermined: String(localized: "The host isn’t ready yet")
        }
        return Finding(
            kind: .agents, headline: headline,
            steps: [Step(String(localized: "Open this host in Settings > Hosts to finish setting it up."))])
    }

    /// 中繼模式(#980):手機 → 網路 → 中繼服務(房間金鑰、連線)→ 電腦在不在線上 → 電腦上的 Purrdr。
    /// 中繼的錯誤(任何連線方式都一樣說),或連線方式是中繼時的連線錯誤;其他錯誤交給一般規則。
    private static func relayFinding(for error: any Error, method: HostConfiguration.ConnectionMethod?) -> Finding? {
        if let relay = error as? RelayConnectionError { return relayLimitFinding(relay) }
        guard method == .relay else { return nil }
        switch error {
        case HostServiceError.unreachable, HostServiceError.hostNotFound, HostServiceError.notOnTailnet:
            return Finding(
                kind: .relayHost, headline: String(localized: "The host isn’t online"),
                steps: [
                    Step(String(localized: "Make sure the host is awake and connected to the internet.")),
                    Step(String(localized: "On the host, run this to check Purrdr:"), command: "purrdr status"),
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
        let guidance = HostErrorText.relayGuidance(error)
        return Finding(
            kind: guidance.concernsHost ? .relayHost : .relay, headline: guidance.headline,
            steps: guidance.steps.map { Step($0) })
    }

    /// 配對、權杖與主機身分的錯誤:各自說清楚是哪一種,絕不說成「沒回應」(身分驗證失敗是安全訊號)。
    /// 沒有對應說法的錯誤回 `nil`。
    private static func identityFinding(for error: HostServiceError, method: HostConfiguration.ConnectionMethod?) -> Finding? {
        let kind: Segment.Kind = method == .https ? .link : method == .relay ? .relay : .signIn
        let connectAgain = Step(String(localized: "In Settings > Hosts, open this host to connect again."))
        let removeAndAdd = Step(String(localized: "If you changed this host on purpose, remove it in Settings > Hosts and add it again."))
        let checkFirst = Step(String(localized: "If you didn’t change it, don’t connect. Check the host first."))
        switch error {
        case .pairingCodeInvalid:
            return Finding(kind: kind, headline: String(localized: "This pairing code doesn’t work, or nobody can approve this device yet"), steps: newCodeSteps)
        case .pairingCodeExpired:
            return Finding(kind: kind, headline: String(localized: "This pairing code expired"), steps: newCodeSteps)
        case .notPaired:
            return Finding(kind: kind, headline: String(localized: "This device isn’t connected to the host"), steps: [connectAgain])
        case .deviceTokenInvalid:
            return Finding(kind: kind, headline: String(localized: "The host doesn’t recognize this device"), steps: [connectAgain])
        case .deviceTokenRevoked:
            return Finding(kind: kind, headline: String(localized: "This device was removed from the host"), steps: [connectAgain])
        case .devicePendingApproval:
            return Finding(
                kind: kind, headline: String(localized: "This device is waiting for approval"),
                steps: [Step(String(localized: "On a device already connected to this host, approve this one."))])
        case .readOnlyDevice:
            return Finding(
                kind: kind, headline: String(localized: "This device can only view"),
                steps: [Step(String(localized: "To send things from this device, connect it to the host again with a new pairing code."))])
        case .protocolVersionUnsupported:
            return Finding(
                kind: .purrdr, headline: String(localized: "Purrdr and the host don’t match"),
                steps: [Step(String(localized: "Update Purrdr on this iPhone and on the host, then try again."))])
        case .hostIdentityInvalid:
            return Finding(
                kind: kind, headline: String(localized: "This host couldn’t prove who it is"),
                steps: [Step(String(localized: "Check that you’re connecting to the right host, then try again."))])
        case .hostIdentityChanged:
            return Finding(kind: kind, headline: String(localized: "This host doesn’t look like the one you added"), steps: [checkFirst, removeAndAdd])
        case .tlsKeyChanged:
            return Finding(
                kind: kind, headline: String(localized: "The host’s TLS key has changed"),
                steps: [Step(String(localized: "Pair again: on the host, get a new pairing QR code, then scan it here."))])
        case .hostIdentityMissing:
            return Finding(kind: kind, headline: String(localized: "This host didn’t show who it is"), steps: [checkFirst, removeAndAdd])
        default:
            return nil
        }
    }

    private static var newCodeSteps: [Step] {
        [
            Step(String(localized: "On the host, run this to get a new code:"), command: "purrdr pair --wait"),
            Step(String(localized: "Leave that screen open until this device is connected.")),
            Step(String(localized: "Enter the new code here.")),
        ]
    }

    /// 配對停下來:一律要使用者重新開始,沒有略過或退回的選項。
    private static func pairingFinding(_ error: HostPairingError, method: HostConfiguration.ConnectionMethod?) -> Finding {
        let kind: Segment.Kind = method == .https ? .link : method == .relay ? .relay : .signIn
        switch error {
        case .hostServiceOutdated:
            return Finding(
                kind: .purrdr, headline: String(localized: "Purrdr on the host is out of date"),
                steps: [Step(String(localized: "On the host, run this:"), command: "purrdr-host-service update")] + newCodeSteps)
        case .addressNotSupported:
            return Finding(
                kind: kind, headline: String(localized: "What you entered can’t be used to pair"),
                steps: [
                    Step(String(localized: "On the host, run this to get a new code:"), command: "purrdr pair --wait"),
                    Step(String(localized: "Then enter exactly what it shows.")),
                ])
        case .stopped:
            return Finding(kind: kind, headline: String(localized: "Pairing stopped"), steps: newCodeSteps)
        case .timedOut:
            return Finding(kind: kind, headline: String(localized: "The host didn’t finish pairing in time"), steps: newCodeSteps)
        case .denied:
            return Finding(kind: kind, headline: String(localized: "The request was declined"), steps: newCodeSteps)
        case .expired:
            return Finding(kind: kind, headline: String(localized: "Time ran out"), steps: newCodeSteps)
        }
    }

    private static var purrdrNotAnswering: Finding {
        Finding(
            kind: .purrdr, headline: String(localized: "Purrdr on the host isn’t answering"),
            steps: [Step(String(localized: "On the host, run this to check Purrdr:"), command: "purrdr status")])
    }

    private static func unreachable(_ method: HostConfiguration.ConnectionMethod?, reach: HostReach?) -> Finding {
        Finding(kind: .network, headline: String(localized: "Can’t reach the host"), steps: reachSteps(method, reach: reach))
    }

    private static func reachSteps(_ method: HostConfiguration.ConnectionMethod?, reach: HostReach?) -> [Step] {
        let awake = Step(String(localized: "Make sure the host is awake."))
        if method == .relay { return [Step(String(localized: "Check this iPhone’s internet connection.")), awake] }
        let sameNetwork = Step(String(localized: "Make sure this iPhone is on the same network as the host."))
        let router = Step(String(localized: "Set up your router first so connections from outside can reach this host."))
        if method == .openSSH, reach != .tailscale { return [awake, reach == .anywhere ? router : sameNetwork] }
        if method == .https, reach == .sameNetwork {
            return [sameNetwork, awake, Step(String(localized: "On the host, run this to check Purrdr:"), command: "purrdr status")]
        }
        if method == .https, reach == .anywhere { return [awake, router] }
        return [
            Step(String(localized: "Turn on Tailscale on this iPhone.")), awake,
            Step(String(localized: "On the host, run this to check Tailscale is on:"), command: "tailscale status"),
        ]
    }

    private static func rawReason(for error: any Error) -> String? {
        if let details = HostErrorText.details(for: error) { return details }
        if case HostServiceBridgeError.failed(let code, let message) = error { return "exit \(code): \(message)" }
        return "\(type(of: error)): \(error)"
    }
}
