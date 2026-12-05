import Foundation
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrSSH
import Synchronization
import Testing

/// 加入主機時檢查、同意、代裝主機服務(ADR-0018、raychiutw/purrdr.ios#778):同意前不寫主機,失敗有原因,可還原。
@Suite("主機服務代裝", .timeLimit(.minutes(1)))
struct HostServiceInstallerTests {
    struct Reply {
        var stdout = ""
        var stderr = ""
        var exitCode: Int32 = 0
    }

    /// 記下每個指令、依指令內容回覆的 exec。
    final class Host: Sendable {
        private let commandLog = Mutex<[String]>([])
        private let reply: @Sendable (String) -> Reply

        init(_ reply: @escaping @Sendable (String) -> Reply) { self.reply = reply }

        var commands: [String] { commandLog.withLock { $0 } }

        func execute(_ command: String) -> any ExecSession {
            commandLog.withLock { $0.append(command) }
            let answer = reply(command)
            let session = ScriptedExecSession()
            if !answer.stdout.isEmpty { session.sendStdout(Data(answer.stdout.utf8)) }
            if !answer.stderr.isEmpty { session.sendStderr(answer.stderr) }
            session.exit(answer.exitCode)
            return session
        }
    }

    static let installSucceeded = """
        {"ok":true,"https_address":null,"settings":{"port":{"value":47820,"source":"default"}},"warnings":["PATH 已更新"],"pair_command":"purrdr pair","bridge_executable":"/home/u/.purrdr/host-service/bin/purrdr-host-service"}

        """

    static func installer(_ host: Host) -> HostServiceInstaller {
        HostServiceInstaller(execute: { host.execute($0) })
    }

    static var fullConsent: HostServiceInstallConsent {
        HostServiceInstallConsent(acknowledging: HostServiceInstallChange.allCases)!
    }

    // MARK: - 同意

    @Test("同意畫面列出主機服務、自動啟動、hook")
    func planListsEveryChange() {
        #expect(HostServiceInstallChange.allCases == [.hostService, .autostart, .agentHooks])
    }

    @Test("同意必須確認全部項目,少一項就拿不到同意")
    func consentNeedsEveryChange() {
        #expect(HostServiceInstallConsent(acknowledging: HostServiceInstallChange.allCases) != nil)
        for missing in HostServiceInstallChange.allCases {
            let allButOne = HostServiceInstallChange.allCases.filter { $0 != missing }
            #expect(HostServiceInstallConsent(acknowledging: allButOne) == nil, "少了 \(missing) 仍拿到同意")
        }
        #expect(HostServiceInstallConsent(acknowledging: []) == nil)
    }

    // MARK: - 檢查(唯讀)

    @Test("檢查:已裝的主機服務回版本,只送唯讀的 version 指令")
    func checkFindsInstalledVersion() async throws {
        let host = Host { _ in Reply(stdout: "installed: 0.19.0\nlatest: 0.19.0 (up to date)\n") }

        let result = try await Self.installer(host).check()

        #expect(result == .installed(version: "0.19.0"))
        #expect(host.commands == [HostServiceCommand.version])
    }

    @Test("檢查:找不到執行檔(exit 127)就是沒裝,不寫主機")
    func checkReportsMissingExecutable() async throws {
        let host = Host { _ in Reply(stderr: "sh: command not found", exitCode: 127) }

        let result = try await Self.installer(host).check()

        #expect(result == .notInstalled)
        #expect(host.commands == [HostServiceCommand.version])
    }

    @Test("檢查:version 回報 not installed 也是沒裝")
    func checkReportsNotInstalledText() async throws {
        let host = Host { _ in Reply(stdout: "installed: not installed\n") }

        #expect(try await Self.installer(host).check() == .notInstalled)
    }

    @Test("檢查:舊版主機服務不認得 version(exit 2)當作已安裝但版本未知")
    func checkTreatsUsageErrorAsInstalledButUnknown() async throws {
        let host = Host { _ in Reply(stderr: "unknown subcommand", exitCode: 2) }

        #expect(try await Self.installer(host).check() == .installed(version: nil))
    }

    // MARK: - 安裝

    @Test("安裝:不詢問、略過 Tailscale,經一行安裝腳本,成功回橋接執行檔與警告")
    func installRunsNonInteractiveScript() async throws {
        let host = Host { _ in Reply(stdout: Self.installSucceeded) }

        let installation = try await Self.installer(host).install(consent: Self.fullConsent)

        #expect(host.commands == [HostServiceCommand.install])
        #expect(HostServiceCommand.install.hasSuffix("| sh -s -- --yes --json --no-tailscale"))
        #expect(HostServiceCommand.install.contains("https://github.com/raychiutw/purrdr.host/releases/latest/download/install.sh"))
        #expect(installation.httpsAddress == nil)
        #expect(installation.bridgeExecutable == "/home/u/.purrdr/host-service/bin/purrdr-host-service")
        #expect(installation.warnings == ["PATH 已更新"])
    }

    @Test("安裝:stdout 前面有別的輸出時,取最後一個 JSON 物件")
    func installReadsLastJSONLine() async throws {
        let host = Host { _ in Reply(stdout: "downloading...\n{\"progress\":50}\n" + Self.installSucceeded) }

        let installation = try await Self.installer(host).install(consent: Self.fullConsent)

        #expect(installation.warnings == ["PATH 已更新"])
    }

    @Test(
        "安裝失敗:主機回的錯誤種類對應到使用者看得懂的原因",
        arguments: [
            ("consent_required", HostServiceInstallProblem.consentRequired),
            ("autostart_failed", HostServiceInstallProblem.autostartFailed),
            ("https_port_taken", HostServiceInstallProblem.portTaken),
            ("io_error", HostServiceInstallProblem.cannotWrite),
            ("host_environment", HostServiceInstallProblem.unsupportedHost),
        ])
    func installFailureKinds(kind: String, problem: HostServiceInstallProblem) async throws {
        let failure = "{\"ok\":false,\"error\":{\"kind\":\"\(kind)\",\"message\":\"原因文字\"},\"rerun_command\":\"x\"}\n"
        let host = Host { _ in Reply(stdout: failure, exitCode: 1) }

        await #expect(throws: HostServiceInstallFailure(problem: problem, detail: "原因文字")) {
            _ = try await Self.installer(host).install(consent: Self.fullConsent)
        }
    }

    @Test("安裝失敗:沒有 JSON、下載失敗的腳本訊息 → 連不到下載來源")
    func installDownloadFailure() async throws {
        let message = "purrdr-host-service install: download failed: https://github.com/x (no network, or the Release does not exist); nothing was installed."
        let host = Host { _ in Reply(stderr: message, exitCode: 1) }

        await #expect(throws: HostServiceInstallFailure(problem: .downloadFailed, detail: message)) {
            _ = try await Self.installer(host).install(consent: Self.fullConsent)
        }
    }

    @Test("安裝失敗:不支援的系統訊息 → 不能安裝")
    func installUnsupportedSystem() async throws {
        let message = "purrdr-host-service install: unsupported system: FreeBSD."
        let host = Host { _ in Reply(stderr: message, exitCode: 1) }

        await #expect(throws: HostServiceInstallFailure(problem: .unsupportedHost, detail: message)) {
            _ = try await Self.installer(host).install(consent: Self.fullConsent)
        }
    }

    @Test("安裝失敗:其他失敗保留主機的原文,不吞掉")
    func installUnknownFailureKeepsMessage() async throws {
        let host = Host { _ in Reply(stderr: "boom", exitCode: 9) }

        await #expect(throws: HostServiceInstallFailure(problem: .other, detail: "boom")) {
            _ = try await Self.installer(host).install(consent: Self.fullConsent)
        }
    }

    // MARK: - 還原

    @Test("還原:執行主機服務自己的 uninstall,回到安裝前")
    func uninstallRunsHostUninstall() async throws {
        let host = Host { _ in Reply(stdout: "Uninstalled.\n") }

        try await Self.installer(host).uninstall()

        #expect(host.commands == [HostServiceCommand.uninstall])
        #expect(HostServiceCommand.uninstall == "\"$HOME\"/'.purrdr/host-service/bin/purrdr-host-service' uninstall")
    }

    @Test("還原:本來就沒裝(exit 127)不算失敗")
    func uninstallWhenAbsent() async throws {
        let host = Host { _ in Reply(stderr: "command not found", exitCode: 127) }

        try await Self.installer(host).uninstall()
    }

    @Test("還原失敗:帶主機的原文")
    func uninstallFailure() async throws {
        let host = Host { _ in Reply(stderr: "permission denied", exitCode: 1) }

        await #expect(throws: HostServiceInstallFailure(problem: .other, detail: "permission denied")) {
            try await Self.installer(host).uninstall()
        }
    }

    // MARK: - Windows

    @Test("Windows:version 與 uninstall 執行 %USERPROFILE% 底下的 exe")
    func windowsVersionAndUninstall() throws {
        for (command, subcommand) in [(HostServiceCommand.version, "version"), (HostServiceCommand.uninstall, "uninstall")] {
            let invocation = try WindowsCommand.translate(command)
            let script = try #require(PowerShell.script(inEncodedCommand: invocation.command))
            #expect(script.contains("purrdr-host-service.exe'"))
            #expect(script.contains("& $h '\(subcommand)'"))
        }
    }

    @Test("Windows:安裝經 install.ps1,同樣不詢問、略過 Tailscale,失敗以非零結束")
    func windowsInstall() throws {
        let invocation = try WindowsCommand.translate(HostServiceCommand.install)
        let script = try #require(PowerShell.script(inEncodedCommand: invocation.command))

        #expect(script.contains("https://github.com/raychiutw/purrdr.host/releases/latest/download/install.ps1"))
        #expect(script.contains("--yes --json --no-tailscale"))
        #expect(script.contains("exit 1"))
    }
}
