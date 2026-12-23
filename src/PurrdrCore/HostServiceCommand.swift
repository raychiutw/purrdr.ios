import Foundation

/// SSH 經主機服務執行檔做的事(ADR-0018):橋接到 127.0.0.1 的主機服務、登入後換裝置權杖。
/// 指令是 POSIX 形式;Windows 主機由 `WindowsHostChannel` 換成 PowerShell。
public enum HostServiceCommand {
    /// 家目錄底下的安裝位置(與 `purrdr-host-service update` 相同)。
    package static let executable = ".purrdr/host-service/bin/purrdr-host-service"

    /// `purrdr-host-service bridge`:stdin／stdout 接到本機的主機服務,上面跑 WebSocket。
    public static let bridge = invocation("bridge")
    /// `purrdr-host-service ssh-pair`:stdin 讀 `SshPairRequest`,stdout 回 `PairResponse` 或 `ErrorMessage`。
    public static let sshPair = invocation("ssh-pair")

    /// 橋接找不到執行中的主機服務時的結束碼(purrdr.host `host_bridge::NOT_RUNNING_EXIT_CODE`)。
    public static let notRunningExitCode: Int32 = 3
    /// shell 找不到指令(主機服務沒裝)。
    public static let notFoundExitCode: Int32 = 127
    /// 參數錯誤(舊版主機服務不認得這個子命令)。
    public static let usageExitCode: Int32 = 2

    /// `purrdr-host-service version`:已安裝的版本(唯讀)。
    public static let version = invocation("version")
    /// `purrdr-host-service uninstall`:照安裝紀錄完整還原。
    public static let uninstall = invocation("uninstall")
    /// 一行安裝腳本(不詢問、`--json`、略過 Tailscale)。只有使用者同意之後才能執行(`HostServiceInstaller.install(consent:)`)。
    public static let install = "curl -fsSL \(installScriptURL) | sh -s -- --yes --json --no-tailscale"

    /// 安裝腳本的下載位置:`src/` 只有這一處寫網址(`InstallScriptURLGuardTests` 守門)。
    private static let downloadURL = "https://github.com/raychiutw/purrdr.host/releases/latest/download/"
    package static let installScriptURL = "\(downloadURL)install.sh"
    package static let windowsInstallScriptURL = "\(downloadURL)install.ps1"
    package static let installArguments = "--yes --json --no-tailscale"

    /// 給使用者在主機上貼的一行安裝指令(互動式,會顯示選單)。
    public static func userInstall(on system: HostOperatingSystem) -> String {
        system == .windows ? "irm \(windowsInstallScriptURL) | iex" : "curl -fsSL \(installScriptURL) | sh"
    }
    /// 裝好後給使用者在**新開的**終端機貼的指令(中繼的 `relay set` 在 `RelaySetupCode.hostCommand`)。
    public static let userTailscaleSet = "purrdr tailscale set"
    /// Linux 上 `tailscale serve` 要先讓自己的帳號能改設定(主機端設定失敗時的提示)。
    public static let linuxTailscaleOperator = "sudo tailscale set --operator=$USER"
    public static let userPair = "purrdr pair"

    package static let defaultListenPort = 47_821

    package static func userPublicAddressSet(_ address: HostPublicAddress, listenPort: Int) -> String {
        let port = address.port ?? listenPort
        let target = address.host.contains(":") ? "'[\(address.host)]:\(port)'" : "\(address.host):\(port)"
        return "purrdr https set \(target) --listen-port \(listenPort)"
    }

    package static let subcommands = ["bridge", "ssh-pair", "version", "uninstall"]

    package static func invocation(_ subcommand: String) -> String {
        "\"$HOME\"/'\(executable)' \(subcommand)"
    }
}
