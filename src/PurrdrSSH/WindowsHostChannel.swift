import Foundation
import PurrdrCore

/// Windows 主機的主機通道(#26):包住真正的通道，把 app 送出的 POSIX 指令換成 PowerShell 方言。
///
/// 呼叫端(連線測試的 herdr 指令、主機服務的安裝與橋接)照常送 POSIX 指令，不知道主機是 Windows;
/// 換方言集中在這一層(`WindowsCommand`)。認不得的指令丟 `WindowsCommandError.unsupported`,不會把 POSIX
/// 腳本送到 Windows 上執行。
///
/// - 一般指令：整段包成 `-EncodedCommand`(`PowerShell.encodedCommand`)。
/// - PTY 不帶指令(登入 Shell)時原樣交給主機：sshd 開使用者的預設 shell(行為規格 §11.1)。
public struct WindowsHostChannel: HostChannel {
    private let base: any HostChannel

    public init(_ base: any HostChannel) {
        self.base = base
    }

    public func execute(_ command: String) async throws -> any ExecSession {
        let invocation = try WindowsCommand.translate(command)
        return try await base.execute(invocation.command)
    }

    public func openPTY(_ request: PTYRequest) async throws -> any PTYSession {
        guard let command = request.command else {
            // 登入 Shell:不依賴 OpenSSH 的 DefaultShell(預設 cmd),明確開 PowerShell(#732)。
            var login = request
            login.command = WindowsCommand.loginShell
            return try await base.openPTY(login)
        }
        let invocation = try WindowsCommand.translate(command)
        var translated = request
        translated.command = invocation.command
        return try await base.openPTY(translated)
    }

    public func disconnect() async {
        await base.disconnect()
    }

    public func allowTailscaleCheckRetry() async {
        await base.allowTailscaleCheckRetry()
    }

    public func beginQuickDisconnectDetection() async {
        await base.beginQuickDisconnectDetection()
    }

    public func endQuickDisconnectDetection() async {
        await base.endQuickDisconnectDetection()
    }
}

/// 換成 PowerShell 後要執行的東西。
struct WindowsInvocation: Equatable {
    var command: String
}

/// 把 app 的 POSIX 指令換成 PowerShell(行為規格 §11.2)。
enum WindowsCommand {
    /// cmd 的命令列上限(OpenSSH 預設 shell 是 cmd 時)。
    static let commandLimit = 8_191

    /// 登入 Shell 的指令(#732):互動的 `powershell.exe -NoLogo -NoExit`,啟動時先把主控台輸入輸出設成 UTF-8
    /// (Windows PowerShell 5.1 預設 OEM code page,繁中是 CP950,中文會亂碼)。
    /// 設定經 `-EncodedCommand`(純 base64),內文沒有引號與 `$`。
    /// 整串外包一組雙引號:PTY 模式下 sshd 把指令原樣接在 DefaultShell 的 `-c` 後面,Git Bash 不加引號只拿得到第一個字。
    /// 不加 `-NoProfile`:使用者的 profile 照常載入。
    static let loginShell: String = {
        let script = "$u=New-Object Text.UTF8Encoding $false;[Console]::InputEncoding=$u;[Console]::OutputEncoding=$u;$OutputEncoding=$u"
        let encoded = PowerShell.encodedCommand(script)
        return "\"powershell.exe -NoLogo -NoExit -EncodedCommand " + String(encoded.split(separator: " ").last!) + "\""
    }()

    static func translate(_ command: String) throws -> WindowsInvocation {
        // 喚醒探測只看通道活不活，exit code 不重要:不必付 PowerShell 的啟動成本(0.6–2.5 s,§7.5 的期限是 3 秒)。
        if command == WakeProbe.command { return WindowsInvocation(command: command) }
        if let script = herdr(command) ?? hostService(command) ?? hostServiceInstall(command) { return try inline(script) }
        throw WindowsCommandError.unsupported(command)
    }

    static func inline(_ script: String) throws -> WindowsInvocation {
        let command = PowerShell.encodedCommand(script)
        guard command.count <= commandLimit else { throw WindowsCommandError.commandTooLong }
        return WindowsInvocation(command: command)
    }

    // MARK: - 主機服務

    /// `HostServiceCommand` 的橋接與換權杖 → `%USERPROFILE%\.purrdr\host-service\bin\purrdr-host-service.exe`(找不到 exit 127)。
    /// 包裝本身不往 stdout 印東西:stdin／stdout 直接接到通道(同 herdr bridge),橋接上跑的是二進位的 WebSocket 框架。
    static func hostService(_ command: String) -> String? {
        guard let subcommand = HostServiceCommand.subcommands.first(where: { HostServiceCommand.invocation($0) == command }) else {
            return nil
        }
        let executable = HostServiceCommand.executable.replacingOccurrences(of: "/", with: "\\") + ".exe"
        return """
            $ProgressPreference='SilentlyContinue'
            $h=Join-Path $env:USERPROFILE \(PowerShell.quote(executable))
            if(-not(Test-Path -LiteralPath $h)){[Console]::Error.Write("purrdr-host-service: command not found`n");exit \(HostServiceCommand.notFoundExitCode)}
            & $h \(PowerShell.quote(subcommand))
            exit $LASTEXITCODE
            """
    }

    /// `HostServiceCommand.install` → 一行安裝腳本 `install.ps1`(不詢問、`--json`、略過 Tailscale)。腳本失敗是 throw:接住後寫到 stderr、以非零結束。
    static func hostServiceInstall(_ command: String) -> String? {
        guard command == HostServiceCommand.install else { return nil }
        return """
            $ProgressPreference='SilentlyContinue'
            try{& ([scriptblock]::Create((irm \(PowerShell.quote(HostServiceCommand.windowsInstallScriptURL))))) \(HostServiceCommand.installArguments)}catch{[Console]::Error.Write("$($_.Exception.Message)`n");exit 1}
            exit 0
            """
    }

    // MARK: - herdr

    /// `HerdrCommand` 的 `PATH=… '<herdr>' <參數…>` → `& $h <參數…>; exit $LASTEXITCODE`。
    ///
    /// - herdr 由安裝程式放在 PATH 上;找不到預設的 `herdr` 時試相容別名
    ///   `%LOCALAPPDATA%\Programs\Herdr\bin\herdr.exe`(herdr 文件 `windows-beta.mdx`)。都沒有 → exit 127。
    /// - `~/` 開頭的路徑接在 `%USERPROFILE%` 後面。
    /// - Windows 不支援 live handoff:`update --handoff` 換成 `update`,伺服器要使用者在主機上重啟才換版。
    /// - 包裝本身不往 stdout 印任何東西(PowerShell 自己印的是 `\r\n`);herdr 的 stdin／stdout 直接接到通道。
    static func herdr(_ command: String) -> String? {
        let prefix = HerdrCommand.pathPrefix + " "
        guard command.hasPrefix(prefix), let words = PosixWords.split(command.dropFirst(prefix.count)),
              let program = words.first, program.quoted else { return nil }
        var arguments = words.dropFirst().map(\.text)
        if arguments == ["update", "--handoff"] { arguments = ["update"] }
        let isDefault = !program.homeRelative && program.text == "herdr"
        let path = program.homeRelative
            ? "$h=Join-Path $env:USERPROFILE \(PowerShell.quote(program.text))"
            : "$h=\(PowerShell.quote(program.text))"
        let missing = #"[Console]::Error.Write("herdr: command not found`n");exit 127"#
        let lookup = isDefault
            ? #"if(-not(Get-Command $h -CommandType Application -ErrorAction SilentlyContinue)){$h=Join-Path $env:LOCALAPPDATA 'Programs\Herdr\bin\herdr.exe';if(-not(Test-Path -LiteralPath $h)){"# + missing + "}}"
            : #"if(-not(Get-Command $h -CommandType Application -ErrorAction SilentlyContinue)){"# + missing + "}"
        return """
            $ProgressPreference='SilentlyContinue'
            \(path)
            \(lookup)
            & $h \(arguments.map(PowerShell.quote).joined(separator: " "))
            exit $LASTEXITCODE
            """
    }
}

/// `HerdrCommand` 產生的 POSIX 字詞：單引號字串(`'"'"'` 是一個單引號)、`"$HOME"/'…'`、不需引號的字。
struct PosixWords {
    struct Word: Equatable {
        var text: String
        /// 有引號(herdr 路徑一定有;`uname` 這種裸字沒有)。
        var quoted: Bool
        /// `"$HOME"/'…'`:相對家目錄。
        var homeRelative: Bool
    }

    static func split(_ text: Substring) -> [Word]? {
        var words: [Word] = []
        var current: Word?
        var rest = text
        while let character = rest.first {
            rest = rest.dropFirst()
            switch character {
            case " ":
                if let word = current { words.append(word) }
                current = nil
            case "'", "\"":
                let content: String
                if character == "'" {
                    guard let end = rest.firstIndex(of: character) else { return nil }
                    content = String(rest[..<end])
                    rest = rest[rest.index(after: end)...]
                } else {
                    // 已知的 `"$HOME"/` 前綴;其餘雙引號是 `PosixShell.quote` 為含反斜線的字串產生的(`\\`、`\"`、`\$` 跳脫)。
                    if rest.hasPrefix("$HOME\"/"), current == nil {
                        rest = rest.dropFirst("$HOME\"/".count)
                        current = Word(text: "", quoted: true, homeRelative: true)
                        continue
                    }
                    guard let (decoded, remainder) = PosixShell.doubleQuotedContent(rest) else { return nil }
                    content = decoded
                    rest = remainder
                }
                var word = current ?? Word(text: "", quoted: true, homeRelative: false)
                word.text += content
                word.quoted = true
                current = word
            default:
                guard character.isLetter || character.isNumber || "-_.:=/,".contains(character) else { return nil }
                var word = current ?? Word(text: "", quoted: false, homeRelative: false)
                word.text.append(character)
                current = word
            }
        }
        if let word = current { words.append(word) }
        return words
    }
}
