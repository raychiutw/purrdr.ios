import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

@Suite("連線測試(儲存主機前)")
struct HostProbeTests {
    static let herdr = HerdrInstallation()

    static func healthyHost() async -> FakeHost {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await host.expect(HerdrCommand.version(herdr), reply: FakeReply(stdout: Data("herdr 0.9.5\n".utf8)))
        return host
    }

    @Test("偵測主機 OS 與 herdr 版本;Agent 列表與整合清單由主機服務提供,不再經 herdr bridge")
    func reportsHostDetails() async throws {
        let host = await Self.healthyHost()

        let report = try await HostProbe(channel: host, herdr: Self.herdr).run()

        #expect(report.operatingSystem == .macOS)
        #expect(report.herdrVersion == HerdrVersion("0.9.5"))
        #expect(await host.executions.filter { $0.command == HerdrCommand.bridge(Self.herdr) }.isEmpty)
        #expect(await host.unmetExpectations.isEmpty)
    }

    @Test("找不到 herdr(exit 127):不是連線失敗,回報沒有版本,連上之後的「還差一步」處理")
    func herdrNotInstalled() async throws {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Linux\n".utf8)))
        await host.expect(HerdrCommand.version(Self.herdr), reply: FakeReply(stderr: Data("sh: 1: herdr: not found\n".utf8), exitCode: 127))

        let report = try await HostProbe(channel: host, herdr: Self.herdr).run()

        #expect(report == HostProbeReport(operatingSystem: .linux, herdrVersion: nil, usesCustomHerdrPath: false))
    }

    @Test("使用者填了 herdr 路徑卻找不到:回報是自訂路徑,說明才能提示路徑可能不對")
    func herdrMissingAtCustomPath() async throws {
        let herdr = HerdrInstallation(path: "/opt/herdr/bin/herdr")
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Linux\n".utf8)))
        await host.expect(HerdrCommand.version(herdr), reply: FakeReply(exitCode: 127))

        let report = try await HostProbe(channel: host, herdr: herdr).run()

        #expect(report.usesCustomHerdrPath)
    }

    @Test("安裝的 herdr 低於 0.9.5:回報版本，等使用者確認才更新")
    func installedHerdrTooOld() async {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await host.expect(HerdrCommand.version(Self.herdr), reply: FakeReply(stdout: Data("herdr 0.9.3\n".utf8)))

        await #expect(throws: HostProbeError.herdrOutdated(HerdrVersion("0.9.3")!)) {
            _ = try await HostProbe(channel: host, herdr: Self.herdr).run()
        }
        #expect(await host.executions.map(\.command) == [HerdrCommand.operatingSystem, HerdrCommand.version(Self.herdr)])
    }

    @Test("確認後更新 herdr:macOS／Linux 執行 update --handoff,伺服器自己交接到新版")
    func updatesHerdr() async throws {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Linux\n".utf8)))
        await host.expect(HerdrCommand.update(Self.herdr), reply: FakeReply(stdout: Data("updated\n".utf8)))

        let outcome = try await HostProbe(channel: host, herdr: Self.herdr).updateHerdr()

        #expect(outcome == .handedOff)
        #expect(await host.executions.map(\.command) == [HerdrCommand.operatingSystem, HerdrCommand.update(Self.herdr)])
    }

    @Test("Windows 主機更新 herdr:只跑 update(沒有 live handoff),要使用者在主機上重啟伺服器(行為規格 §11.1)")
    func updatesHerdrOnWindows() async throws {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Fixtures.data("windows/uname.mingw.stdout.txt")))
        await host.expect(
            PowerShell.encodedCommand(WindowsHostChannelTests.herdrScript("'update'")), reply: FakeReply(stdout: Data("updated\n".utf8)))

        let outcome = try await HostProbe(channel: host, herdr: Self.herdr).updateHerdr()

        #expect(outcome == .restartServerRequired)
        #expect(await host.unmetExpectations.isEmpty)
    }

    @Test("更新失敗時帶回主機的錯誤訊息")
    func updateFailure() async {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("Darwin\n".utf8)))
        await host.expect(HerdrCommand.update(Self.herdr), reply: FakeReply(stderr: Data("network unreachable\n".utf8), exitCode: 1))

        await #expect(throws: HostProbeError.updateFailed("network unreachable")) {
            try await HostProbe(channel: host, herdr: Self.herdr).updateHerdr()
        }
    }

    // MARK: - Windows 主機(#26)

    static func windowsHerdr(_ arguments: String) -> String {
        PowerShell.encodedCommand(WindowsHostChannelTests.herdrScript(arguments))
    }

    /// 偵測到 Windows 之後的連線測試：每個 herdr 指令都包成 PowerShell。
    static func expectHealthyWindowsHerdr(on host: FakeHost) async {
        await host.expect(windowsHerdr("'--version'"), reply: FakeReply(stdout: Data("herdr 0.9.5\n".utf8)))
    }

    @Test("Git Bash 的 uname(MINGW64_NT-…、MSYS_NT-…)認成 Windows,之後的 herdr 指令都走 PowerShell", arguments: [
        Fixtures.data("windows/uname.mingw.stdout.txt"), Data("MSYS_NT-10.0-19045\n".utf8),
    ])
    func windowsGitBash(uname: Data) async throws {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: uname))
        await Self.expectHealthyWindowsHerdr(on: host)

        let report = try await HostProbe(channel: host, herdr: Self.herdr).run()

        #expect(report.operatingSystem == .windows)
        #expect(report.herdrVersion == HerdrVersion("0.9.5"))
        #expect(await host.unmetExpectations.isEmpty)
    }

    @Test("預設 shell 是 cmd(uname 什麼都不印、exit 0)或 PowerShell(CommandNotFound、exit 1):再以 PowerShell 探測 Windows", arguments: [
        FakeReply(), FakeReply(stderr: Fixtures.data("windows/uname.powershell.stderr.txt"), exitCode: 1),
    ])
    func windowsWithoutUname(uname: FakeReply) async throws {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: uname)
        await host.expect(PowerShell.windowsProbe, reply: FakeReply(stdout: Data("purrdr-windows".utf8)))
        await Self.expectHealthyWindowsHerdr(on: host)

        let report = try await HostProbe(channel: host, herdr: Self.herdr).run()

        #expect(report.operatingSystem == .windows)
        #expect(await host.unmetExpectations.isEmpty)
    }

    @Test("沒有 uname、PowerShell 探測也不認得:不支援的作業系統")
    func unknownOperatingSystem() async {
        let host = FakeHost()
        await host.expect(HerdrCommand.operatingSystem, reply: FakeReply(stdout: Data("SunOS\n".utf8)))
        await host.expect(PowerShell.windowsProbe, reply: FakeReply(stderr: Data("sh: powershell.exe: not found\n".utf8), exitCode: 127))

        await #expect(throws: HostProbeError.unsupportedOperatingSystem("SunOS")) {
            _ = try await HostProbe(channel: host, herdr: Self.herdr).run()
        }
    }

    @Test("Windows 探測的腳本只往 stdout 寫標記(沒有 \\r\\n),不印 PowerShell 的進度")
    func windowsProbeScript() {
        #expect(PowerShell.script(inEncodedCommand: PowerShell.windowsProbe)
            == "$ProgressPreference='SilentlyContinue';[Console]::Out.Write('purrdr-windows')")
    }
}

@Suite("herdr 版本")
struct HerdrVersionTests {
    @Test("以數值比較，不是字串比較(0.10.0 > 0.9.5)")
    func numericComparison() throws {
        #expect(try #require(HerdrVersion("0.10.0")) > #require(HerdrVersion("0.9.5")))
        #expect(try #require(HerdrVersion("0.9.4")) < HerdrVersion.minimumSupported)
        #expect(HerdrVersion("0.9.5") == HerdrVersion.minimumSupported)
    }

    @Test("容忍前導 v、herdr 前綴與 build 尾碼;無法解析就是 nil")
    func lenientParsing() {
        #expect(HerdrVersion("v0.9.6-beta.2") == HerdrVersion("0.9.6"))
        #expect(HerdrVersion("herdr 0.9.5\n") == HerdrVersion("0.9.5"))
        #expect(HerdrVersion("usage: herdr-core") == nil)
    }
}
