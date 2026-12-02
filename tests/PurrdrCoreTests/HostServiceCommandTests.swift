import Foundation
import PurrdrCore
@testable import PurrdrSSH
import Testing

/// SSH 執行主機服務的指令(ADR-0018):POSIX 指向家目錄的安裝位置,Windows 換成 PowerShell 且 stdin／stdout 直接接到通道。
@Suite("主機服務指令")
struct HostServiceCommandTests {
    @Test("POSIX:家目錄底下安裝好的執行檔")
    func posix() {
        #expect(HostServiceCommand.bridge == #""$HOME"/'.purrdr/host-service/bin/purrdr-host-service' bridge"#)
        #expect(HostServiceCommand.sshPair == #""$HOME"/'.purrdr/host-service/bin/purrdr-host-service' ssh-pair"#)
    }

    @Test(
        "Windows:執行 %USERPROFILE% 底下的 .exe,找不到 exit 127,包裝不往 stdout 印東西",
        arguments: [(HostServiceCommand.bridge, "bridge"), (HostServiceCommand.sshPair, "ssh-pair")])
    func windows(command: String, subcommand: String) throws {
        let invocation = try WindowsCommand.translate(command)

        #expect(invocation.stdinScript == nil)
        let script = try #require(PowerShell.script(inEncodedCommand: invocation.command))
        #expect(script == """
            $ProgressPreference='SilentlyContinue'
            $h=Join-Path $env:USERPROFILE '.purrdr\\host-service\\bin\\purrdr-host-service.exe'
            if(-not(Test-Path -LiteralPath $h)){[Console]::Error.Write("purrdr-host-service: command not found`n");exit 127}
            & $h '\(subcommand)'
            exit $LASTEXITCODE
            """)
    }
}
