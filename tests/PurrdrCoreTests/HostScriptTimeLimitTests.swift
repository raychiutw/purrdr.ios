import Foundation
@testable import PurrdrCore
@testable import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 主機腳本的自我時限(#92):一次性腳本超過時限就結束自己與子程序，不在主機上留下程序。
@Suite("主機腳本時限")
struct HostScriptTimeLimitTests {
    @Test("一次性的 POSIX 主機指令都帶時限;長時間串流(bridge、Pane 終端機)不帶")
    func oneShotPosixCommandsCarryTimeLimit() throws {
        let oneShot = [
            TranscriptCommand.command("true", arguments: ["a"]),
        ]
        for command in oneShot {
            #expect(command.contains(HostScriptTimeLimit.posixMarker), "\(command.prefix(120))")
        }
        let streams = [HerdrCommand.bridge(), HerdrCommand.terminalSessionControl(target: "p", columns: 80, rows: 24)]
        for command in streams {
            #expect(!command.contains(HostScriptTimeLimit.posixMarker))
        }
    }

    @Test("Windows 的 herdr bridge 不帶時限(長時間串流)")
    func windowsBridgeCarriesNoTimeLimit() throws {
        let bridge = try #require(PowerShell.script(inEncodedCommand: try WindowsCommand.translate(HerdrCommand.bridge()).command))
        #expect(!bridge.contains("$purrdrLimit"))
    }

    #if os(macOS)
    @Test("沒卡住的 POSIX 腳本：輸出與 exit code 不變")
    func normalPosixScriptKeepsOutputAndExitCode() async throws {
        let host = try LocalShellHost.temporary()
        let output = try await host.execute(Self.posixCommand(HostScriptTimeLimit.posix("printf 'a b'; exit 3", seconds: "30")))
            .collectOutput()

        #expect(output.stdoutText == "a b")
        #expect(output.exitCode == 3)
    }

    static func posixCommand(_ script: String) -> String {
        "/bin/sh -c " + PosixShell.quote(script) + " purrdr"
    }
    #endif
}
