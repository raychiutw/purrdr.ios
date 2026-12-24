import Foundation
import PurrdrCore

/// 在主機上安裝主機服務的步驟(#1581):新增主機引導(HTTPS、中繼)與 SSH 代裝失敗的備用共用,指令只經 `HostServiceCommand`。
/// 純值:系統與連線方式決定步驟;畫面是 `HostInstallStepsView`。
enum HostServiceInstallGuide {
    static let installOptions = URL(string: "https://raychiutw.github.io/purrdr/host-service/#install-options")!

    static func steps(for system: HostOperatingSystem, connection: HostConfiguration.ConnectionMethod) -> [AddHostGuideInstruction] {
        let after =
            switch connection {
            case .relay, .https:
                String(localized: "When it finishes, close that window and open a new one. The purrdr command only works in a new window.")
            case .tailscaleSSH, .openSSH:
                String(localized: "When it finishes, come back here and tap Try Again.")
            }
        return [
            AddHostGuideInstruction(text: openTerminal(on: system)),
            AddHostGuideInstruction(text: pasteText(on: system), command: HostServiceCommand.userInstall(on: system)),
            AddHostGuideInstruction(
                text: system == .macOS
                    ? String(localized: "When a list appears, press Return to install.")
                    : String(localized: "When a list appears, press Enter to install.")),
            AddHostGuideInstruction(text: after),
            AddHostGuideInstruction(
                text: String(localized: "Want to change a setting first? Open this section."),
                details: advanced(for: system), detailsTitle: String(localized: "Advanced: Custom Settings")),
        ]
    }

    /// HTTPS:裝好後在新視窗顯示配對 QR code。新增主機引導與主機編輯器共用。
    /// Tailscale 是選用的(purrdr.host ADR-0035:安裝與 HTTPS 都不綁它)。
    static func pairingSteps(for system: HostOperatingSystem) -> [AddHostGuideInstruction] {
        let allowTailscale =
            system == .linux
            ? [
                AddHostGuideInstruction(
                    text: String(localized: "In the new window, paste this line, then press Enter. Type your password if it asks."),
                    command: HostServiceCommand.linuxTailscaleOperator)
            ] : []
        return allowTailscale + [
            AddHostGuideInstruction(
                text: system == .macOS
                    ? String(localized: "In the new window, paste this line, then press Return.")
                    : String(localized: "In the new window, paste this line, then press Enter."),
                command: HostServiceCommand.userTailscaleSet),
            AddHostGuideInstruction(
                text: system == .macOS
                    ? String(localized: "The first time, it asks you to agree that this host’s Tailscale name becomes public. Type y, then press Return.")
                    : String(localized: "The first time, it asks you to agree that this host’s Tailscale name becomes public. Type y, then press Enter.")),
            AddHostGuideInstruction(text: String(localized: "If it says the port is in use, paste the line it shows you.")),
            AddHostGuideInstruction(
                text: String(localized: "Paste this line too. A QR code appears on that host."), command: HostServiceCommand.userPair),
            leaveScreenOpen,
            AddHostGuideInstruction(
                text: String(localized: "If purrdr pair isn’t found, open a new terminal window, or run it with the full path printed at the end of the install.")),
        ]
    }

    /// 配對要做的事,新增主機引導與連線方式表單共用:知道位址時由位址種類決定;還沒有位址時看使用者選的方式。
    static func pairingSteps(
        for system: HostOperatingSystem?, address: HostServiceAddress?, loaded: HostServiceAddress?,
        route: HostPairingRoute = .tailscale
    ) -> [AddHostGuideInstruction] {
        guard let address else {
            return route == .tailscale ? pairingSteps(for: system ?? .macOS) : []
        }
        switch HostReach(host: address.hostName) {
        case .tailscale?: return pairingSteps(for: system ?? .macOS)
        // 看不出種類(單一名稱多半是 Tailscale 的短名稱):選了自己的位址才當成一般位址。
        case nil where route == .tailscale: return pairingSteps(for: system ?? .macOS)
        case .sameNetwork?, .anywhere?, nil:
            // 掃到或存著的位址視為主機已經設定好。
            guard address != loaded, let target = HostOwnAddress(address) else { return qrCodeSteps(for: system) }
            // 沒有路由器轉送時,手機直接連到這個埠,主機就監聽它。
            let home = loaded.flatMap { HostReach(host: $0.hostName) == .sameNetwork ? $0 : nil }
            let listenPort = target.needsRouter ? home.map(listenPort(of:)) ?? HostServiceCommand.defaultListenPort : address.port
            return addressSteps(for: system, address: target, listenPort: listenPort)
        }
    }

    /// 配對指令一定帶著這一句:那個畫面關掉,驗證碼就沒地方輸入。
    private static var leaveScreenOpen: AddHostGuideInstruction {
        AddHostGuideInstruction(text: String(localized: "Leave that screen open until this device is connected."))
    }

    static func listenPort(of address: HostServiceAddress) -> Int {
        address.port == 443 && address.tlsPin == nil ? HostServiceCommand.defaultListenPort : address.port
    }

    static func qrCodeSteps(for system: HostOperatingSystem?) -> [AddHostGuideInstruction] {
        [
            AddHostGuideInstruction(text: openTerminal(on: system)),
            AddHostGuideInstruction(text: pasteText(on: system), command: HostServiceCommand.userPair),
            leaveScreenOpen,
        ]
    }

    static func publicAddressSteps(for system: HostOperatingSystem?, address: HostPublicAddress, listenPort: Int) -> [AddHostGuideInstruction] {
        addressSteps(for: system, address: address.address, listenPort: listenPort)
    }

    /// 在主機上設定 HTTPS 位址;要從外面連的位址多路由器與關 Wi-Fi 那兩步。
    private static func addressSteps(for system: HostOperatingSystem?, address: HostOwnAddress, listenPort: Int) -> [AddHostGuideInstruction] {
        var steps = [
            AddHostGuideInstruction(text: openTerminal(on: system)),
            AddHostGuideInstruction(text: pasteText(on: system), command: HostServiceCommand.userAddressSet(address, listenPort: listenPort)),
        ]
        if address.needsRouter {
            let port = String(address.port ?? listenPort)
            let target = String(listenPort)
            steps.append(AddHostGuideInstruction(text: String(localized: "On your router, forward TCP port \(port) to port \(target) on that host.")))
        }
        steps += [
            AddHostGuideInstruction(text: String(localized: "If that host asks to allow incoming connections, allow it.")),
            AddHostGuideInstruction(
                text: String(localized: "Paste this line too. A QR code appears on that host."), command: HostServiceCommand.userPair),
            leaveScreenOpen,
        ]
        if address.needsRouter {
            steps.append(
                AddHostGuideInstruction(
                    text: String(localized: "Turn off Wi-Fi on this iPhone, then scan the new QR code. That checks it works away from home.")))
        }
        return steps
    }

    private static func openTerminal(on system: HostOperatingSystem?) -> String {
        switch system {
        case nil: String(localized: "On that host, open Terminal. On Windows, open PowerShell.")
        case .macOS: String(localized: "On that Mac, press Command-Space, type Terminal, then press Return.")
        case .linux: String(localized: "On that Linux host, open Terminal.")
        case .windows: String(localized: "On that Windows host, open the Start menu, type PowerShell, then press Enter.")
        }
    }

    private static func pasteText(on system: HostOperatingSystem?) -> String {
        system == .macOS
            ? String(localized: "Paste this line, then press Return.")
            : String(localized: "Paste this line, then press Enter.")
    }

    /// 進階自訂設定:內容與主機端官網 install-options 一致。
    private static func advanced(for system: HostOperatingSystem) -> [AddHostGuideInstruction] {
        let isWindows = system == .windows
        var steps = [
            AddHostGuideInstruction(text: String(localized: "herdr session name."), command: "--session <name>"),
            AddHostGuideInstruction(text: String(localized: "Turn automatic updates on."), command: "--auto-update"),
            AddHostGuideInstruction(text: String(localized: "Turn automatic updates off."), command: "--no-auto-update"),
            AddHostGuideInstruction(
                text: String(localized: "Make the purrdr command available in new terminal windows."), command: "--path"),
            AddHostGuideInstruction(
                text: String(localized: "Don’t make the purrdr command available in new terminal windows."), command: "--no-path"),
        ]
        if isWindows {
            let script = HostServiceCommand.windowsInstallScriptURL
            steps += [
                AddHostGuideInstruction(
                    text: String(localized: "To choose settings in one line, use this form instead (example: herdr session work)."),
                    command: "& ([scriptblock]::Create((irm \(script)))) --session work"),
                AddHostGuideInstruction(
                    text: String(localized: "Or use this form."),
                    command: "$env:PURRDR_SESSION='work'; irm \(script) | iex"),
            ]
        } else {
            let command = HostServiceCommand.userInstall(on: system)
            let script = HostServiceCommand.installScriptURL
            steps += [
                AddHostGuideInstruction(
                    text: String(localized: "To choose settings in one line, use this form instead (example: herdr session work)."),
                    command: "\(command) -s -- --session work"),
                AddHostGuideInstruction(
                    text: String(localized: "Or use this form."),
                    command: "curl -fsSL \(script) | PURRDR_SESSION=work sh -s --"),
            ]
        }
        steps.append(
            AddHostGuideInstruction(
                text: String(localized: "See all install options on the website."),
                link: installOptions, linkTitle: String(localized: "Install Options")))
        return steps
    }
}
