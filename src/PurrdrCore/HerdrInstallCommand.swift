// herdr 官方安裝指令(#1580):網址只寫在這個檔案(`InstallScriptURLGuardTests` 守門)。
import Foundation

public enum HerdrInstallCommand {
    public static func install(on system: HostOperatingSystem) -> String {
        switch system {
        case .macOS, .linux: "curl -fsSL https://herdr.dev/install.sh | sh"
        case .windows: #"powershell -ExecutionPolicy Bypass -c "irm https://herdr.dev/install.ps1 | iex""#
        }
    }

    /// 裝好之後啟動的指令。
    public static let start = "herdr"
}
