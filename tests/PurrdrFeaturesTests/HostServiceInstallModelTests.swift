import Foundation
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import Synchronization
import Testing

/// 加入主機的檢查、同意、代裝畫面 model(#778):同意前不寫主機、不同意什麼都不改、失敗有原因、可還原。
@MainActor
@Suite("主機服務代裝畫面", .timeLimit(.minutes(1)))
struct HostServiceInstallModelTests {
    struct Answer {
        var stdout = ""
        var stderr = ""
        var exitCode: Int32 = 0
    }

    /// 立刻回覆的 exec,並記下每個指令。
    final class Host: Sendable {
        private let commandLog = Mutex<[String]>([])
        private let answer: @Sendable (String) -> Answer

        init(_ answer: @escaping @Sendable (String) -> Answer) { self.answer = answer }

        var commands: [String] { commandLog.withLock { $0 } }

        func execute(_ command: String) -> any ExecSession {
            commandLog.withLock { $0.append(command) }
            return CannedExec(answer(command))
        }
    }

    struct CannedExec: ExecSession {
        let output: AsyncThrowingStream<ExecOutput, any Error>

        init(_ answer: Answer) {
            output = AsyncThrowingStream { continuation in
                if !answer.stdout.isEmpty { continuation.yield(.stdout(Data(answer.stdout.utf8))) }
                if !answer.stderr.isEmpty { continuation.yield(.stderr(Data(answer.stderr.utf8))) }
                continuation.yield(.exit(code: answer.exitCode))
                continuation.finish()
            }
        }

        func write(_ data: Data) async throws {}
        func closeStdin() async {}
        func close() async {}
    }

    nonisolated static let installSucceeded = "{\"ok\":true,\"https_address\":null,\"warnings\":[],\"bridge_executable\":\"/bin/x\"}\n"

    static func model(_ host: Host, minimum: HostServiceVersion = HostServiceFeature.highestRequiredVersion) -> HostServiceInstallModel {
        HostServiceInstallModel(installer: HostServiceInstaller(execute: { host.execute($0) }), minimum: minimum)
    }

    @Test("沒裝主機服務:停在同意畫面,列出四項改動,主機只收到唯讀檢查")
    func notInstalledWaitsForConsent() async {
        let host = Host { _ in Answer(stderr: "command not found", exitCode: 127) }
        let model = Self.model(host)

        await model.check()

        #expect(model.phase == .needsConsent)
        #expect(model.changes == [.hostService, .autostart, .agentHooks, .eventLog])
        #expect(host.commands == [HostServiceCommand.version])
    }

    @Test("已經裝了:不問也不裝")
    func installedSkipsConsent() async {
        let host = Host { _ in Answer(stdout: "installed: 0.19.0\n") }
        let model = Self.model(host)

        await model.check()
        await model.agree()

        #expect(model.phase == .alreadyInstalled(version: "0.19.0"))
        #expect(host.commands == [HostServiceCommand.version])
    }

    @Test("同意後才安裝")
    func agreeInstalls() async {
        let host = Host { command in
            command == HostServiceCommand.install ? Answer(stdout: Self.installSucceeded) : Answer(stderr: "command not found", exitCode: 127)
        }
        let model = Self.model(host)

        await model.check()
        await model.agree()

        #expect(model.phase == .installed(HostServiceInstallation(httpsAddress: nil, bridgeExecutable: "/bin/x", warnings: [])))
        #expect(host.commands == [HostServiceCommand.version, HostServiceCommand.install])
    }

    @Test("沒有先檢查、還沒顯示同意畫面時,同意不會安裝")
    func agreeBeforeConsentScreenDoesNothing() async {
        let host = Host { _ in Answer(stdout: Self.installSucceeded) }
        let model = Self.model(host)

        await model.agree()

        #expect(host.commands.isEmpty)
    }

    @Test("不同意:主機沒有任何寫入")
    func declineWritesNothing() async {
        let host = Host { _ in Answer(stderr: "command not found", exitCode: 127) }
        let model = Self.model(host)

        await model.check()
        model.decline()
        await model.agree()

        #expect(model.phase == .declined)
        #expect(host.commands == [HostServiceCommand.version])
    }

    @Test("安裝失敗:停在失敗並帶原因,重新檢查後可再同意")
    func failureThenRetry() async {
        let host = Host { command in
            if command == HostServiceCommand.install {
                return Answer(stdout: "{\"ok\":false,\"error\":{\"kind\":\"https_port_taken\",\"message\":\"x\"}}\n", exitCode: 1)
            }
            return Answer(stderr: "command not found", exitCode: 127)
        }
        let model = Self.model(host)

        await model.check()
        await model.agree()
        #expect(model.phase == .failed(HostServiceInstallFailure(problem: .portTaken, detail: "x")))

        await model.check()
        #expect(model.phase == .needsConsent)
    }

    @Test("還原:移除主機服務")
    func restoreUninstalls() async {
        let host = Host { _ in Answer(stdout: "Uninstalled.\n") }
        let model = Self.model(host)

        await model.restore()

        #expect(model.phase == .removed)
        #expect(host.commands == [HostServiceCommand.uninstall])
    }

    @Test("主機服務太舊(比 app 要求的最低版本舊):不退回舊腳本,到同意畫面更新")
    func tooOldGoesToConsent() async {
        let host = Host { _ in Answer(stdout: "installed: 0.10.0\n") }
        let model = Self.model(host)

        await model.check()

        #expect(model.phase == .needsConsent)
        #expect(model.isUpdate)
    }

    @Test("版本夠新就不問;預設門檻是 app 要求的最高版本")
    func currentEnoughSkipsConsent() async {
        let required = HostServiceFeature.highestRequiredVersion
        let host = Host { _ in Answer(stdout: "installed: \(required)\n") }
        let model = Self.model(host)

        await model.check()

        #expect(model.phase == .alreadyInstalled(version: required.description))
        #expect(!model.isUpdate)
    }
}
