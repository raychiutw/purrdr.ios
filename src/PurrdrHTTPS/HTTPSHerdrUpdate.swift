import Foundation
import PurrdrCore

/// 主機服務代為更新 herdr(`herdr.update.check`／`herdr.update`／`herdr.update.status`,purrdr.host#575):中繼與 HTTPS 共用。
extension HTTPSHostConnection: HerdrUpdating {
    public func herdrUpdateCheck() async throws -> HerdrUpdateCheck {
        // 主機每次都向官方的版本清單查,期限比一般指令寬。
        let reply = try await sendHerdrUpdate(HostCommandDeadline.maximumRead) { .herdrUpdateCheck(.init(requestId: $0)) }
        guard case .herdrUpdateCheckResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return HerdrUpdateCheck(
            installedVersion: result.installedVersion, runningVersion: result.runningVersion, latestVersion: result.latestVersion,
            updateAvailable: result.updateAvailable, method: Self.method(result.method), command: result.command)
    }

    public func herdrUpdateStatus() async throws -> HerdrUpdateProgress {
        let reply = try await sendHerdrUpdate(HostCommandDeadline.standard) { .herdrUpdateStatus(.init(requestId: $0)) }
        guard case .herdrUpdateStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.progress(
            result.phase, from: result.fromVersion, to: result.toVersion, failure: result.failure, detail: result.detail,
            command: result.command)
    }

    public func startHerdrUpdate() async throws -> HerdrUpdateProgress {
        let reply = try await sendHerdrUpdate(HostCommandDeadline.standard) { .herdrUpdate(.init(requestId: $0)) }
        guard case .herdrUpdateResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return Self.progress(
            result.phase, from: result.fromVersion, to: result.toVersion, failure: result.failure, detail: result.detail,
            command: result.command)
    }

    /// 整段(含撥號、握手與能力檢查)都在期限內;能力沒宣告就不送。
    private func sendHerdrUpdate(
        _ deadline: Duration, _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await withinDeadline(deadline) { connection in
            let welcome = try await connection.hostServiceInfo()
            guard await connection.hostAdvertises(.herdrUpdate) == true else {
                throw HostServiceError.hostServiceUpdateRequired(.herdrUpdate, installedVersion: welcome.hostServiceVersion)
            }
            return try await connection.sendKeepingSession(make).reply
        }
        if case .errorMessage(let message) = reply { throw HTTPSHostConnection.error(for: message) }
        return reply
    }

    private static func method(_ wire: HostServiceProtocol.HerdrUpdateMethod) -> HerdrUpdateMethod {
        switch wire {
        case .byPurrdr: .byPurrdr
        case .homebrew: .homebrew
        case .mise: .mise
        case .nix: .nix
        case .needsPermission: .needsPermission
        case .sessionsMustStop: .sessionsMustStop
        case .notInstalled: .notInstalled
        case .unknown: .unknown
        case .unrecognized: .unrecognized
        }
    }

    private static func progress(
        _ phase: HostServiceProtocol.HerdrUpdatePhase, from: String?, to: String?, failure: HostServiceProtocol.HerdrUpdateFailure?,
        detail: String?, command: String?
    ) -> HerdrUpdateProgress {
        let mapped: HerdrUpdateProgress.Phase = switch phase {
        case .idle, .unrecognized: .idle
        case .updating: .updating
        case .done: .done
        case .failed: .failed(Self.failure(failure), detail: detail, command: command)
        }
        return HerdrUpdateProgress(
            mapped, fromVersion: from, toVersion: to, hasUnrecognizedValue: phase == .unrecognized || failure == .unrecognized)
    }

    private static func failure(_ wire: HostServiceProtocol.HerdrUpdateFailure?) -> HerdrUpdateFailure {
        switch wire {
        case .network: .network
        case .verification: .verification
        case .permission: .permission
        case .packageManager: .packageManager
        case .sessionsMustStop: .sessionsMustStop
        case .notInstalled: .notInstalled
        case .timeout: .timeout
        case .other, .unrecognized, nil: .other
        }
    }
}
