import Crypto
import Foundation
@testable import PurrdrCore
@testable import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 對真實 Windows 主機(OpenSSH + herdr Windows 版)的整合測試(#26),以環境變數開啟(預設不跑;CI 不跑)。
///
/// ```bash
/// PURRDR_WINDOWS_HOST=user@host[:port] PURRDR_WINDOWS_KEY=~/.ssh/<私鑰> \
///   swift test --filter WindowsRealHostIntegrationTests
/// # 可選:PURRDR_WINDOWS_FINGERPRINT=SHA256:…(比對 TOFU 回報的指紋)
/// ```
///
/// 安全規則：使用者既有的 workspace 只讀(`session.snapshot`、`ping`),不送按鍵、不 attach。會寫入的測試只寫在
/// 在 Git Bash 裡明確以 cmd 或 PowerShell 執行指令：模擬 OpenSSH 預設 shell 是它們的主機(不改主機設定)。
struct DefaultShellChannel: HostChannel {
    enum Shell: String, Sendable, CustomTestStringConvertible {
        case cmd
        case powershell
        var testDescription: String { rawValue }
    }

    let base: any HostChannel
    let shell: Shell

    func execute(_ command: String) async throws -> any ExecSession {
        switch shell {
        case .cmd:
            // MSYS 會把 `/c` 改成路徑，所以寫 `//c`;整段以單引號交給 Git Bash。
            try await base.execute("cmd.exe //c " + PosixShell.quote(command))
        case .powershell:
            try await base.execute(PowerShell.encodedCommand(command))
        }
    }

    func openPTY(_ request: PTYRequest) async throws -> any PTYSession { try await base.openPTY(request) }
}

/// 改環境變數後再執行 PowerShell 指令(把測試的家目錄、agent 設定目錄指到暫存資料夾):在腳本最前面加上設定，同一個程序。
struct EnvironmentChannel: HostChannel {
    let base: any HostChannel
    let environment: [String: String]

    func execute(_ command: String) async throws -> any ExecSession {
        guard let script = PowerShell.script(inEncodedCommand: command) else { return try await base.execute(command) }
        let assignments = environment.sorted { $0.key < $1.key }.map { "$env:\($0.key)=\(PowerShell.quote($0.value))" }.joined(separator: ";")
        return try await base.execute(PowerShell.encodedCommand(assignments + "\n" + script))
    }

    func openPTY(_ request: PTYRequest) async throws -> any PTYSession { try await base.openPTY(request) }
}
