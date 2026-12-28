import Foundation
import PurrdrCore

/// 連線與 herdr 錯誤的白話說明。函式庫的錯誤字串不給使用者看(行為規格 §7.6)。
package enum HostErrorText {
    /// - Parameters:
    ///   - connection: 知道連線方式時(主機編輯器)給更具體的說明;不知道時用兩種方式都適用的說法。
    ///   - authentication: OpenSSH 的登入方式。
    package static func message(
        for error: any Error, connection: HostConfiguration.ConnectionMethod? = nil,
        authentication: HostConfiguration.OpenSSHAuthentication? = nil
    ) -> String {
        resolvedMessage(for: error, connection: connection, authentication: authentication)
    }

    /// 已存主機讀不到時的說明:依它的連線方式與登入方式。
    /// HTTPS 用一般說法;`message(for:connection: .https)` 是剛填完位址、請人回去檢查欄位用的。
    package static func message(for error: any Error, savedHost connection: HostConfiguration.Connection?) -> String {
        switch connection {
        case .tailscaleSSH?: message(for: error, connection: .tailscaleSSH)
        case .openSSH(_, let authentication)?: message(for: error, connection: .openSSH, authentication: authentication)
        case .relay?: message(for: error, connection: .relay)
        case .https?, nil: message(for: error)
        }
    }

    private static func resolvedMessage(
        for error: any Error, connection: HostConfiguration.ConnectionMethod?,
        authentication: HostConfiguration.OpenSSHAuthentication?
    ) -> String {
        switch error {
        case SSHConnectionError.authenticationFailed:
            authenticationFailed(connection: connection, authentication: authentication)
        case SSHConnectionError.authenticationMethodNotAccepted:
            switch authentication {
            case .password?:
                String(localized: "This host doesn’t accept password sign-in. Use a key instead, or turn on password sign-in on the host.")
            default:
                String(localized: "This host doesn’t accept key sign-in. Use a password instead, or turn on key sign-in on the host.")
            }
        case SSHConnectionError.connectionRefused:
            switch connection {
            case .tailscaleSSH?: String(localized: "The host refused the connection. Check that Tailscale is on, on the host.")
            case .openSSH?: String(localized: "The host refused the connection. Check that Remote Login is on.")
            case .https?, .relay?, nil: String(localized: "The host refused the connection. Make sure it accepts remote connections.")
            }
        case SSHConnectionError.hostNotFound, SSHConnectionError.timedOut, SSHConnectionError.unreachable:
            unreachableText(error, viaTailscale: connection == .tailscaleSSH)
        case RelayEndpointError.notConfigured:
            String(localized: "Relay Mode needs to be set up on this host again.")
        case HostCredentialError.missingSecret:
            String(localized: "This host’s password or key isn’t on this device. Edit the host and enter it again.")
        case DeviceKeyError.secureEnclaveUnavailable:
            String(localized: "This device can’t create a key. Import a key or use a password.")
        case let error as SSHKeyImportError:
            keyImportMessage(error)
        case HerdrError.herdr(let code, _) where HerdrError.actionNotDoneCodes.contains(code):
            String(localized: "The app for this chat didn’t accept that, so nothing changed.")
        case let error as HostServiceBridgeError:
            bridgeMessage(error)
        case let error as RelayConnectionError:
            relayMessage(error)
        case let error as HostPairingError:
            pairingMessage(error)
        case let error as HostServiceError:
            hostServiceText(error, connection: connection)
        default:
            commonMessage(for: error)
        }
    }

    /// 說明裡不放的原始內容(herdr 的回覆、更新失敗的輸出),畫面收進預設收合的「詳細資訊」(#359);沒有時 `nil`。
    package static func details(for error: any Error) -> String? {
        switch error {
        case HostProbeError.herdr(let message), HostProbeError.updateFailed(let message): message.isEmpty ? nil : message
        default: nil
        }
    }

    /// 匯入私鑰失敗的說明。
    package static func keyImportMessage(_ error: SSHKeyImportError) -> String {
        switch error {
        case .rsaNotSupported:
            String(localized: "This kind of key isn’t supported. Use this device’s key instead.")
        case .unsupportedKeyType(let type):
            String(localized: "\(type) keys aren’t supported. Use this device’s key instead.")
        case .unsupportedFormat:
            String(localized: "This isn’t an OpenSSH private key. Paste the whole file, starting with “-----BEGIN OPENSSH PRIVATE KEY-----”. To convert an older key, run ssh-keygen -p -f on it.")
        case .publicKeyInsteadOfPrivate:
            String(localized: "This is a public key. Paste the private key file instead (the one without .pub).")
        case .passphraseProtected:
            // 只用系統加密，不解 passphrase(見 SSHKeyImportError.passphraseProtected)。
            String(localized: "This key has a passphrase, which isn’t supported. On your computer, run this, then paste the key again: ssh-keygen -p -N \"\" -f <key file>")
        case .malformed:
            String(localized: "This key is incomplete or damaged. Paste the whole file again.")
        }
    }

    /// 連不上主機(#1627):確定經 Tailscale 連線才請人開 Tailscale;一般 SSH 與不知道連線方式時用都適用的說法。
    private static func unreachableText(_ error: any Error, viaTailscale: Bool) -> String {
        switch error {
        case SSHConnectionError.hostNotFound:
            viaTailscale
                ? String(localized: "Couldn’t find this host. Check the address, and that Tailscale is on for this device.")
                : String(localized: "Couldn’t find this host. Check the address, and that this device is on a network that can reach it.")
        case SSHConnectionError.timedOut:
            viaTailscale
                ? String(localized: "The host didn’t answer in time. Make sure it’s awake and Tailscale is on for both devices.")
                : String(localized: "The host didn’t answer in time. Make sure it’s awake and this device is on a network that can reach it.")
        default:
            viaTailscale
                ? String(localized: "Couldn’t reach this host. Make sure Tailscale is on for both devices.")
                : String(localized: "Couldn’t reach this host. Make sure it’s awake and this device is on a network that can reach it.")
        }
    }

    private static func authenticationFailed(
        connection: HostConfiguration.ConnectionMethod?, authentication: HostConfiguration.OpenSSHAuthentication?
    ) -> String {
        switch (connection, authentication) {
        case (.tailscaleSSH?, _):
            String(localized: "Tailscale didn’t let this account sign in. Check the account name and your Tailscale settings.")
        case (.openSSH?, .password?):
            String(localized: "The host didn’t accept this account name and password.")
        case (.openSSH?, .deviceKey?):
            String(localized: "The host didn’t accept this device. Add this device’s key to the host again, and check the account name.")
        case (.openSSH?, _):
            String(localized: "The host didn’t accept this key. Make sure it was added to the host, and check the account name.")
        case (nil, _), (.https?, _), (.relay?, _):
            String(localized: "The host didn’t let this account sign in. Edit the host to check the account name and sign-in method.")
        }
    }

    /// 中繼模式的限制與失敗(#980):一步一句、不寫技術名詞。headline 與步驟是唯一一份來源,
    /// 一句話說明(`relayMessage`)與分段診斷(`ConnectionDiagnosis`)都從它組出,兩處說法一致。
    package struct RelayGuidance: Equatable, Sendable {
        /// 問題出在主機那一端(忙碌);否則是中繼服務這一段。
        package var concernsHost: Bool
        package var headline: String
        package var steps: [String]
    }

    package static func relayGuidance(_ error: RelayConnectionError) -> RelayGuidance {
        switch error {
        case .deviceLimit:
            return RelayGuidance(
                concernsHost: false, headline: String(localized: "This host already has 3 devices connected"),
                steps: [
                    String(localized: "Disconnect Purrdr on another device, then try again."),
                    String(localized: "Or open Settings > Hosts, pick this host, and choose another way to connect."),
                ])
        case .pairingInvalid:
            return RelayGuidance(
                concernsHost: false, headline: String(localized: "Relay Mode needs to be set up again"),
                steps: [String(localized: "Open Settings > Hosts, pick this host, and choose another way to connect.")])
        case .overloaded:
            return RelayGuidance(
                concernsHost: true, headline: String(localized: "The host is busy"),
                steps: [String(localized: "Try again in a moment.")])
        case .unsupportedSuite, .unsupportedResumeVersion:
            return RelayGuidance(
                concernsHost: false, headline: String(localized: "Purrdr is too old for Relay Mode with this host"),
                steps: [String(localized: "Update Purrdr, then try again.")])
        case .handshakeFailed:
            // 已存的中繼主機釘住的公鑰對不上也走這裡(握手失敗):說成「身分和之前記住的不一樣」,不提供略過。
            return RelayGuidance(
                concernsHost: false, headline: String(localized: "This host doesn’t look like the one you added"),
                steps: [
                    String(localized: "Try again."),
                    String(localized: "If it keeps failing, open this host in Settings, remove it, then add it again."),
                ])
        case .closed, .upgradeRejected:
            return RelayGuidance(
                concernsHost: false, headline: String(localized: "Can’t connect to the relay service"),
                steps: [
                    String(localized: "Try again."),
                    String(localized: "If it keeps failing, check this host is the one you added in Settings > Hosts."),
                ])
        }
    }

    /// 中繼模式失敗的一句話說明:headline 加上步驟。
    package static func relayMessage(_ error: RelayConnectionError) -> String {
        let guidance = relayGuidance(error)
        let steps = guidance.steps.joined(separator: " ")
        return String(localized: "\(guidance.headline). \(steps)")
    }

    private static func hostServiceText(_ error: HostServiceError, connection: HostConfiguration.ConnectionMethod?) -> String {
        if connection == .relay, let relay = relayHostServiceMessage(error) { return relay }
        return connection == .https ? hostServiceFlowMessage(error) : hostServiceMessage(error)
    }

    /// 中繼模式下,主機服務錯誤裡「不是 Tailscale 的事」的說法;沒有特別的回 `nil`。
    private static func relayHostServiceMessage(_ error: HostServiceError) -> String? {
        switch error {
        case .unreachable, .hostNotFound, .notOnTailnet:
            String(localized: "The host isn’t online through Relay Mode. Make sure it’s awake and connected to the internet.")
        default:
            nil
        }
    }

    /// 新增或編輯 HTTPS 主機時的連線測試失敗說明(#728):使用者剛填了位址與 Port,
    /// 連不到與「不是 Purrdr」都請他回去檢查這兩個欄位;一步一句、不寫技術名詞。
    package static func hostServiceFlowMessage(_ error: HostServiceError) -> String {
        switch error {
        case .unreachable, .hostNotFound, .connectionLost:
            String(localized: "This address didn’t answer. Check the address and Port. On that host, run purrdr status to see them.")
        case .notHostService:
            String(localized: "This address answered, but it isn’t Purrdr. Check the Port. On that host, run purrdr status to see it.")
        default:
            hostServiceMessage(error)
        }
    }

    /// SSH 橋接主機服務失敗的說明:給不熟悉技術的人看,只說下一步(A2)。
    package static func bridgeMessage(_ error: HostServiceBridgeError) -> String {
        switch error {
        case .notInstalled:
            String(localized: "Purrdr isn’t set up on this host yet. In Settings > Hosts, open this host and tap Install or Update the Host Service.")
        case .updateRequired:
            String(localized: "Purrdr on this host is out of date. In Settings > Hosts, open this host and tap Install or Update the Host Service.")
        case .pairingTimedOut:
            String(localized: "This host didn’t finish connecting in time. Make sure it’s on, then try again.")
        case .failed:
            String(localized: "Couldn’t connect Purrdr to this host. Try again, or open this host in Settings > Hosts and tap Install or Update the Host Service.")
        }
    }

    /// 配對停下來的說明:都要由使用者重新開始。
    package static func pairingMessage(_ error: HostPairingError) -> String {
        switch error {
        case .addressNotSupported:
            String(localized: "This address can’t be used to pair. On the host, run purrdr pair --wait and use the address it shows.")
        case .hostServiceOutdated:
            String(localized: "Purrdr on this host needs an update before you can pair. Update it on the host, then get a new pairing code.")
        case .stopped:
            String(localized: "Pairing stopped because the host didn’t answer the way it should. On the host, run purrdr pair --wait to get a new code.")
        case .timedOut:
            String(localized: "The host didn’t finish pairing in time. On the host, run purrdr pair --wait to get a new code.")
        case .denied:
            String(localized: "The request was declined")
        case .expired:
            String(localized: "Time ran out")
        }
    }

    /// HTTPS 連線方式(主機服務)的說明。權杖失效時引導重新配對。
    package static func hostServiceMessage(_ error: HostServiceError) -> String {
        switch error {
        case .notPaired:
            String(localized: "This device isn’t connected to this host. In Settings > Hosts, open this host to connect again.")
        case .deviceTokenInvalid:
            String(localized: "The host doesn’t recognize this device anymore. In Settings > Hosts, open this host to connect again.")
        case .deviceTokenRevoked:
            String(localized: "This device was removed from the host. In Settings > Hosts, open this host to connect again.")
        case .pairingCodeInvalid:
            String(localized: "This pairing code doesn’t work, or nobody can approve this device yet. On the host, run purrdr pair --wait, leave that screen open, and use the new code.")
        case .pairingCodeExpired:
            String(localized: "This pairing code expired. On the host, run purrdr pair --wait, leave that screen open, and use the new code.")
        case .protocolVersionUnsupported(let supported) where supported.max().map({ $0 < HostServiceProtocol.version }) == true:
            String(localized: "The Purrdr host service on this host is older than this version of Purrdr. Update the host service on the host.")
        case .protocolVersionUnsupported(let supported) where supported.min().map({ $0 > HostServiceProtocol.version }) == true:
            String(localized: "The Purrdr host service on this host is newer than this version of Purrdr. Update Purrdr.")
        case .protocolVersionUnsupported:
            String(localized: "The Purrdr host service on this host doesn’t match this version of Purrdr. Update Purrdr and the host service.")
        case .herdrUnavailable(.notInstalled):
            String(localized: "herdr isn’t installed on this host yet. Set up herdr, then try again.")
        case .herdrUnavailable(.notRunning):
            String(localized: "herdr isn’t running on this host. Start herdr, then try again.")
        case .herdrUnavailable(.undetermined):
            String(localized: "herdr isn’t ready on this host yet. Make sure it’s installed and running, then try again.")
        case .herdrCapabilityMissing:
            String(localized: "herdr on this host is too old for this. Update herdr, then restart it.")
        case .readOnlyDevice:
            String(localized: "This device is paired read-only, so it can’t send anything to this host.")
        case .devicePendingApproval:
            String(localized: "This device is waiting for approval. On a device already connected to this host, approve this one.")
        case .deviceUnknown:
            String(localized: "This host doesn’t have that device anymore. Refresh the list.")
        case .unsupported:
            String(localized: "This isn’t available on this host yet.")
        case .hostServiceUpdateRequired(_, let installedVersion?):
            HostServiceUpdateHint.updateRequired(installedVersion: installedVersion)
        case .hostServiceUpdateRequired(_, nil):
            HostServiceUpdateHint.updateRequired(installedVersion: nil)
        case .hostNotFound:
            String(localized: "Couldn’t find this host. Check the address and this device’s network. If you use Tailscale, make sure it’s on.")
        case .notOnTailnet:
            String(localized: "Tailscale is off on this device. Turn it on, then try again.")
        case .unreachable:
            String(localized: "The host didn’t answer. Make sure it’s awake. If you use Tailscale, make sure it’s on for both devices.")
        case .hostServiceNotRunning:
            String(localized: "The host is reachable, but the Purrdr host service isn’t running. Start it on the host, then try again.")
        case .connectionLost:
            String(localized: "The connection dropped. Try again.")
        case .unexpectedResponse:
            String(localized: "The host service sent a response Purrdr doesn’t understand. Update Purrdr and the host service.")
        case .notHostService:
            String(localized: "This address isn’t a Purrdr host service. Check the address and Port.")
        case .paneChanged:
            String(localized: "This chat changed on the host, so nothing was sent.")
        case .agentSourceUnavailable:
            String(localized: "The app for this chat isn’t available on your host right now. Open it there, then try again.")
        case .queueFull:
            String(localized: "The Send When Done queue is full (20 messages). Wait for some to send or delete one.")
        case .queueItemUnknown:
            String(localized: "That message already left the queue. Refreshing the list.")
        case .agentArgumentNotAllowed:
            String(localized: "The host doesn’t allow that start option, so nothing was started. Start the chat without it.")
        case .launchValueNotOffered:
            String(localized: "The host no longer offers that model or reasoning effort, so nothing was started. Choose again.")
        case .launchOptionsUnsupported:
            String(localized: "The host can’t start this with that model or reasoning effort. Start it without choosing one.")
        case .bypassPermissionsDisabled:
            String(localized: "This host turned off skipping permission checks, so nothing was started. Pick another permission mode. Only someone at the host can turn it back on.")
        case .hostIdentityInvalid:
            String(localized: "This host couldn’t prove it’s the one you added, so Purrdr didn’t connect. Check the address, then try again.")
        case .hostIdentityChanged:
            String(localized: "This host doesn’t look like the one you added, so Purrdr didn’t connect. If you reinstalled it on purpose, remove this host and add it again.")
        case .tlsKeyChanged:
            String(localized: "The host’s TLS key has changed. Pair again.")
        case .hostIdentityMissing:
            String(localized: "This host didn’t show who it is, so Purrdr didn’t connect. It may have been reset or set back to an older version. If that was on purpose, remove this host on this device and add it again.")
        }
    }

    private static func commonMessage(for error: any Error) -> String {
        switch error {
        case SSHConnectionError.hostKeyChanged:
            String(localized: "This host looks different from before. If you didn’t reinstall or reset it, stop and check it in Settings > Hosts.")
        case SSHConnectionError.hostKeyUnverified:
            String(localized: "This host hasn’t been confirmed yet. Test the connection in Settings > Hosts.")
        case SSHConnectionError.tailscaleCheckCancelled:
            String(localized: "Tailscale sign-in was canceled. Try again when you’re ready to sign in.")
        case SSHConnectionError.tailscaleCheckTimedOut:
            String(localized: "The Tailscale sign-in wasn’t finished in time. Try again.")
        case SSHConnectionError.connectionLost, SSHConnectionError.channelRejected:
            String(localized: "The connection dropped. Try again.")
        case HostProbeError.notHerdr:
            String(localized: "The herdr path runs a different program. Check the herdr path.")
        case HostProbeError.serverNotRunning:
            String(localized: "herdr isn’t running on this host. Open herdr there, then test again.")
        case HostProbeError.unsupportedOperatingSystem:
            String(localized: "Purrdr supports macOS, Linux, and Windows hosts.")
        case WindowsCommandError.unsupported:
            String(localized: "This isn’t available on Windows hosts yet.")
        case WindowsCommandError.commandTooLong:
            String(localized: "This request is too long for a Windows host.")
        case HostProbeError.herdr:
            String(localized: "herdr on this host reported a problem. Try again.")
        case HostProbeError.updateFailed:
            String(localized: "Couldn’t update herdr. Try again.")
        default:
            String(localized: "Couldn’t reach this host. Try again.")
        }
    }
}

/// Windows 主機還沒有 PowerShell 版本的功能(主題、用量等以 `localizedDescription` 顯示錯誤的地方)。
extension WindowsCommandError: LocalizedError {
    public var errorDescription: String? { HostErrorText.message(for: self) }
}
