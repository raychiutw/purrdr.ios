import Foundation
import PurrdrCore

/// 加入主機時檢查、代裝與還原主機服務(ADR-0018)。經 SSH 的 exec 執行,指令是 POSIX 形式(Windows 由 `WindowsHostChannel` 換方言)。
///
/// `check()` 只讀;要寫主機的 `install` 必須帶使用者同意(`HostServiceInstallConsent`),沒有同意就送不出指令。
public struct HostServiceInstaller: Sendable {
    private let execute: SSHBridgeHostServiceTransport.Execute
    private let sleep: Sleep

    public init(execute: @escaping SSHBridgeHostServiceTransport.Execute, sleep: @escaping Sleep = Sleeping.task) {
        self.execute = execute
        self.sleep = sleep
    }

    /// 主機有沒有主機服務(只送唯讀的 `version`)。
    public func check() async throws -> HostServiceCheck {
        let result = try await run(HostServiceCommand.version, deadline: .seconds(60))
        switch result.exitCode {
        case HostServiceCommand.notFoundExitCode:
            return .notInstalled
        case 0:
            guard let line = result.stdout.split(separator: "\n").first(where: { $0.hasPrefix("installed:") }) else {
                return .installed(version: nil)
            }
            let value = line.dropFirst("installed:".count).trimmingCharacters(in: .whitespaces)
            return value == "not installed" ? .notInstalled : .installed(version: value)
        case HostServiceCommand.usageExitCode:
            return .installed(version: nil)
        default:
            throw HostServiceInstallFailure(problem: .other, detail: result.message)
        }
    }

    /// 不詢問地安裝(略過 Tailscale)。失敗丟 `HostServiceInstallFailure`,主機上的安裝程式自己會退回。
    public func install(consent: HostServiceInstallConsent) async throws -> HostServiceInstallation {
        _ = consent
        let result = try await run(HostServiceCommand.install, deadline: HostCommandDeadline.download)
        if let report = Self.lastJSONObject(in: result.stdout), let succeeded = report["ok"] as? Bool {
            if succeeded {
                return HostServiceInstallation(
                    httpsAddress: report["https_address"] as? String, bridgeExecutable: report["bridge_executable"] as? String,
                    warnings: report["warnings"] as? [String] ?? [])
            }
            let error = report["error"] as? [String: Any]
            throw HostServiceInstallFailure(
                problem: Self.problem(forKind: error?["kind"] as? String), detail: error?["message"] as? String ?? result.message)
        }
        throw HostServiceInstallFailure(problem: Self.problem(forScriptMessage: result.message), detail: result.message)
    }

    /// 照安裝紀錄完整還原。本來就沒裝不算失敗。
    public func uninstall() async throws {
        let result = try await run(HostServiceCommand.uninstall, deadline: .seconds(60))
        guard result.exitCode == 0 || result.exitCode == HostServiceCommand.notFoundExitCode else {
            throw HostServiceInstallFailure(problem: .other, detail: result.message)
        }
    }

    // MARK: - 執行與解讀

    private struct Result: Sendable {
        var stdout: String
        var stderr: String
        var exitCode: Int32

        /// 給人看的原文:stderr(沒有就用 stdout)。
        var message: String { (stderr.isEmpty ? stdout : stderr).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private func run(_ command: String, deadline: Duration) async throws -> Result {
        try await HostCommandDeadline.run(
            deadline, sleep: sleep,
            open: { try await execute(command) },
            close: { await $0.close() },
            body: { session in
                await session.closeStdin()
                var stdout = Data()
                var stderr = Data()
                var exitCode: Int32 = -1
                for try await event in session.output {
                    switch event {
                    case .stdout(let data): stdout.append(data)
                    case .stderr(let data): stderr.append(data)
                    case .exit(let code, _): exitCode = code
                    }
                }
                return Result(
                    stdout: String(decoding: stdout, as: UTF8.self), stderr: String(decoding: stderr, as: UTF8.self), exitCode: exitCode)
            })
    }

    /// `--json` 時 stdout 最後一個 JSON 物件(前面可能有別的輸出)。
    private static func lastJSONObject(in output: String) -> [String: Any]? {
        for line in output.split(separator: "\n").reversed() {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            return object
        }
        return nil
    }

    private static func problem(forKind kind: String?) -> HostServiceInstallProblem {
        switch kind {
        case "consent_required": .consentRequired
        case "autostart_failed": .autostartFailed
        case "https_port_taken": .portTaken
        case "io_error": .cannotWrite
        case "host_environment": .unsupportedHost
        default: .other
        }
    }

    /// 沒有 JSON(一行安裝腳本在下載階段就失敗)時從訊息判斷原因。
    private static func problem(forScriptMessage message: String) -> HostServiceInstallProblem {
        if message.contains("unsupported system") || message.contains("unsupported architecture") { return .unsupportedHost }
        if message.contains("download failed") || message.contains("checksum mismatch") || message.contains("curl: (") {
            return .downloadFailed
        }
        return .other
    }
}
