/// 把公鑰加進主機 `authorized_keys` 的指令，給使用者在主機的終端機貼上執行。
///
/// Windows 的指令一律只含 ASCII:繁中 Windows 主控台是 CP950,Windows PowerShell 5.1 會把貼上的非 ASCII 讀壞、破壞引號
/// (#342 實測),所以公鑰註解裡的非 ASCII 字元拿掉(整段都拿光就用 `purrdr`)。
///
/// Windows 的路徑與權限依 Microsoft 的 OpenSSH 金鑰管理文件:管理員帳號的金鑰要放
/// `%ProgramData%\ssh\administrators_authorized_keys`,而且只能讓 Administrators 與 SYSTEM 存取。
public enum AuthorizedKeyCommand {
    public enum Platform: CaseIterable, Sendable {
        case macOSAndLinux
        case windows
        case windowsAdministrator
    }

    public static func command(adding key: SSHPublicKey, on platform: Platform) -> String {
        switch platform {
        case .macOSAndLinux:
            return "mkdir -p ~/.ssh && chmod 700 ~/.ssh && echo \(PosixShell.quote(key.openSSH)) >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
        case .windows:
            let key = key.asciiOnly
            return #"New-Item -Force -ItemType Directory -Path "$env:USERPROFILE\.ssh" | Out-Null; "#
                + #"Add-Content -Path "$env:USERPROFILE\.ssh\authorized_keys" -Value "# + powerShellQuote(key.openSSH)
        case .windowsAdministrator:
            let key = key.asciiOnly
            return #"Add-Content -Path "$env:ProgramData\ssh\administrators_authorized_keys" -Value "# + powerShellQuote(key.openSSH)
                + #"; icacls.exe "$env:ProgramData\ssh\administrators_authorized_keys" /inheritance:r /grant "Administrators:F" /grant "SYSTEM:F""#
        }
    }

    /// 從主機檔案拿掉這支公鑰那一行的指令(app 還原不了時,給使用者自己在主機上執行);依公鑰本體比對,不管註解。
    public static func command(removing key: SSHPublicKey, on platform: Platform) -> String {
        let fields = key.openSSH.split(separator: " ")
        let blob = fields.count > 1 ? String(fields[1]) : ""
        switch platform {
        case .macOSAndLinux:
            return "cp ~/.ssh/authorized_keys ~/.ssh/authorized_keys.bak && grep -vF -- \(PosixShell.quote(blob)) ~/.ssh/authorized_keys.bak > ~/.ssh/authorized_keys"
        case .windows:
            return powerShellFilter(#"$env:USERPROFILE\.ssh\authorized_keys"#, blob: blob)
        case .windowsAdministrator:
            return powerShellFilter(#"$env:ProgramData\ssh\administrators_authorized_keys"#, blob: blob)
        }
    }

    private static func powerShellFilter(_ path: String, blob: String) -> String {
        "$f = \"\(path)\"; (Get-Content $f) | Where-Object { $_ -notlike '*\(blob)*' } | Set-Content $f"
    }

    /// PowerShell 單引號字串：內部單引號寫兩次。
    private static func powerShellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
    }
}
