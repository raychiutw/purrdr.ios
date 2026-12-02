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

    public static let version = invocation("version")
    public static let uninstall = invocation("uninstall")
    public static let install = "x"

    package static let subcommands = ["bridge", "ssh-pair"]

    package static func invocation(_ subcommand: String) -> String {
        "\"$HOME\"/'\(executable)' \(subcommand)"
    }
}
