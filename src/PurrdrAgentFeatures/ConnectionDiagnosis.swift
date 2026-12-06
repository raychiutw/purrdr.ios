import Foundation
import PurrdrCore

/// 分段連線診斷(#898):連不上主機時,說明是哪一段出問題、下一步做什麼。
///
/// 純函式:輸入連線方式與錯誤,輸出每段狀態、headline、步驟與原始原因。
/// 主機錯誤畫面與新增主機引導的失敗提醒共用它,兩處說法一致。
/// 段落由手機往主機排:失敗那段前面視為正常、後面還沒走到所以未知。
package struct ConnectionDiagnosis: Equatable, Sendable {
    package struct Segment: Equatable, Sendable {
        package enum Kind: Equatable, Sendable { case phone, network, sshd, serve, hostService, herdr }
        package enum Status: Equatable, Sendable { case ok, failed, unknown }

        package var kind: Kind
        package var status: Status

        /// 畫面上的段落名稱。
        package var title: String {
            switch kind {
            case .phone: String(localized: "This iPhone")
            case .network: String(localized: "Network")
            case .sshd: String(localized: "Remote Login")
            case .serve: String(localized: "Secure address")
            case .hostService: String(localized: "Purrdr on the host")
            case .herdr: String(localized: "herdr")
            }
        }
    }

    /// 一個下一步;有指令時可直接拷貝到主機上執行。
    package struct Step: Equatable, Sendable {
        package var text: String
        package var command: String?
    }

    package var segments: [Segment]
    package var headline: String
    package var steps: [Step]
    /// 原始原因(函式庫的錯誤文字、主機的輸出):只放進預設收合的進階資訊。
    package var rawReason: String?

    package var failedSegment: Segment? { segments.first { $0.status == .failed } }

    /// - Parameter method: 連線方式;`nil` 時用兩種方式都適用的說法(當作 SSH 的段落)。
    package init(method: HostConfiguration.ConnectionMethod?, error: any Error) {
        let kinds = Self.kinds(for: method)
        let failed = Self.failedKind(for: error, method: method)
        segments = kinds.enumerated().map { position, kind in
            guard let failed, let index = kinds.firstIndex(of: failed) else {
                return Segment(kind: kind, status: .unknown)
            }
            return Segment(kind: kind, status: position < index ? .ok : position == index ? .failed : .unknown)
        }
        let content = Self.content(for: failed, error: error, method: method)
        headline = content.headline
        steps = content.steps
        rawReason = Self.rawReason(for: error)
    }

    private static func kinds(for method: HostConfiguration.ConnectionMethod?) -> [Segment.Kind] {
        method == .https
            ? [.phone, .network, .serve, .hostService, .herdr]
            : [.phone, .network, .sshd, .hostService, .herdr]
    }

    /// 哪一段出問題;認不得的錯誤回 `nil`(全部未知)。
    private static func failedKind(for error: any Error, method: HostConfiguration.ConnectionMethod?) -> Segment.Kind? {
        switch error {
        case SSHConnectionError.hostNotFound, SSHConnectionError.timedOut, SSHConnectionError.unreachable,
             SSHConnectionError.connectionLost, SSHConnectionError.channelRejected,
             SSHConnectionError.tailscaleCheckCancelled, SSHConnectionError.tailscaleCheckTimedOut:
            .network
        case SSHConnectionError.connectionRefused, SSHConnectionError.authenticationFailed,
             SSHConnectionError.authenticationMethodNotAccepted, SSHConnectionError.hostKeyChanged,
             SSHConnectionError.hostKeyUnverified:
            .sshd
        case is HostServiceBridgeError:
            .hostService
        case is HostProbeError:
            .herdr
        case let error as HostServiceError:
            hostServiceFailedKind(error, method: method)
        default:
            nil
        }
    }

    private static func hostServiceFailedKind(_ error: HostServiceError, method: HostConfiguration.ConnectionMethod?) -> Segment.Kind {
        switch error {
        case .notOnTailnet, .hostNotFound:
            .network
        case .unreachable, .notHostService, .connectionLost:
            // SSH 橋接把連線層失敗也包成這些;SSH 沒有 Serve 這一段,算在網路。
            method == .https ? .serve : .network
        case .herdrUnavailable, .herdrCapabilityMissing:
            .herdr
        default:
            .hostService
        }
    }

    private static func content(
        for failed: Segment.Kind?, error: any Error, method: HostConfiguration.ConnectionMethod?
    ) -> (headline: String, steps: [Step]) {
        let tailscaleCheck = Step(text: String(localized: "On the host, run this to see if Tailscale is on:"), command: "tailscale status")
        switch failed {
        case .phone?:
            return (String(localized: "This iPhone isn’t online"), [Step(text: String(localized: "Turn on Wi-Fi or cellular data, then try again."), command: nil)])
        case .network?:
            return (
                String(localized: "Can’t reach the host over the network"),
                [
                    Step(text: String(localized: "Turn on Tailscale on this iPhone."), command: nil),
                    tailscaleCheck,
                    Step(text: String(localized: "Make sure the host is awake."), command: nil),
                ])
        case .sshd?:
            return (
                String(localized: "The host didn’t accept the sign-in"),
                [Step(text: HostErrorText.message(for: error, connection: method), command: nil)])
        case .serve?:
            return (
                String(localized: "The secure address didn’t answer"),
                [
                    Step(text: String(localized: "On the host, run this to see the address and Port:"), command: "purrdr status"),
                    Step(text: String(localized: "Check the address and Port in this host’s settings."), command: nil),
                ])
        case .hostService?:
            if case HostServiceError.hostServiceNotRunning = error { return (hostServiceStopped, hostServiceStoppedSteps) }
            if case HostServiceBridgeError.notInstalled = error { return notInstalled }
            if case HostServiceBridgeError.updateRequired = error { return outdated }
            return (
                String(localized: "The Purrdr host service didn’t respond"),
                [
                    Step(text: HostErrorText.message(for: error, connection: method), command: nil),
                    Step(text: String(localized: "On the host, run this to check it:"), command: "purrdr status"),
                ])
        case .herdr?:
            return (
                String(localized: "herdr isn’t ready on the host"),
                [Step(text: HostErrorText.message(for: error, connection: method), command: nil)])
        case nil:
            return (
                String(localized: "Couldn’t connect to this host"),
                [
                    Step(text: HostErrorText.message(for: error, connection: method), command: nil),
                    tailscaleCheck,
                ])
        }
    }

    private static var hostServiceStopped: String { String(localized: "The Purrdr host service isn’t running") }

    private static var hostServiceStoppedSteps: [Step] {
        [
            Step(text: String(localized: "On the host, run this to see what’s wrong:"), command: "purrdr status"),
            Step(text: String(localized: "Then try again."), command: nil),
        ]
    }

    private static var notInstalled: (String, [Step]) {
        (
            String(localized: "Purrdr isn’t set up on the host"),
            [Step(text: String(localized: "In Hosts, open this host and tap Install or Update the Host Service."), command: nil)])
    }

    private static var outdated: (String, [Step]) {
        (
            String(localized: "Purrdr on the host is out of date"),
            [Step(text: String(localized: "On the host, run this:"), command: "purrdr-host-service update")])
    }

    private static func rawReason(for error: any Error) -> String? {
        if let details = HostErrorText.details(for: error) { return details }
        switch error {
        case let error as HostServiceBridgeError:
            if case .failed(let code, let message) = error { return "exit \(code): \(message)" }
            return "\(error)"
        default:
            // 型別與 case 名稱足夠回報問題。
            return "\(type(of: error)): \(error)"
        }
    }
}
