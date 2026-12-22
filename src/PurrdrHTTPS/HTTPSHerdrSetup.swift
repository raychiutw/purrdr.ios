import Foundation
import PurrdrCore

/// 主機沒有 herdr 時幫忙安裝或啟動(`herdr.setup`／`herdr.setup.status`,purrdr.host ADR-0040):SSH 橋接、中繼與 HTTPS 共用。
/// 舊版主機服務沒有 `herdr_setup`,herdr 不能用時連握手都會被拒;那時只能回報「還沒準備好」,不能代勞。
extension HTTPSHostConnection: HerdrSetupHosting {
    public func herdrSetupSupport() async throws -> HerdrSetupSupport {
        let welcome: HostServiceProtocol.Welcome
        do {
            welcome = try await withinDeadline(HostCommandDeadline.standard) { try await $0.hostServiceInfo() }
        } catch HostServiceError.herdrUnavailable {
            return HerdrSetupSupport(system: nil, canSetUp: false, isReadOnly: false)
        }
        let system: HostOperatingSystem? = switch welcome.hostOs {
        case "macos": .macOS
        case "linux": .linux
        case "windows": .windows
        default: nil
        }
        return HerdrSetupSupport(
            system: system, canSetUp: HostServiceFeature.herdrSetup.isAdvertised(in: welcome.features),
            isReadOnly: welcome.readOnly, hasUnrecognizedValue: welcome.hostOs != nil && system == nil)
    }

    public func herdrSetupStatus() async throws -> HerdrSetupReport {
        do {
            let support = try await herdrSetupSupport()
            guard support.canSetUp else {
                _ = try await readSnapshot()
                return HerdrSetupReport(.ready)
            }
            let reply = try await sendHerdrSetup { .herdrSetupStatus(.init(requestId: $0)) }
            guard case .herdrSetupStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
            return try await report(
                phase: result.phase, state: result.herdrState, failure: result.failure, detail: result.detail)
        } catch HostServiceError.herdrUnavailable(let reason) {
            return HerdrSetupReport(.notReady(reason, .idle))
        }
    }

    public func startHerdrSetup() async throws -> HerdrSetupReport {
        let reply = try await sendHerdrSetup { .herdrSetup(.init(requestId: $0)) }
        guard case .herdrSetupResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return try await report(phase: result.phase, state: result.herdrState, failure: result.failure, detail: result.detail)
    }

    /// 整段(含撥號、握手與能力檢查)都在期限內;能力沒宣告就不送。
    private func sendHerdrSetup(
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let reply = try await withinDeadline(HostCommandDeadline.standard) { connection in
            let welcome = try await connection.hostServiceInfo()
            guard HostServiceFeature.herdrSetup.isAdvertised(in: welcome.features) else {
                throw HostServiceError.hostServiceUpdateRequired(.herdrSetup, installedVersion: welcome.hostServiceVersion)
            }
            return try await connection.sendKeepingErrors(make)
        }
        if case .errorMessage(let message) = reply { throw HTTPSHostConnection.error(for: message) }
        return reply
    }

    private func report(
        phase: HostServiceProtocol.HerdrSetupPhase, state: HostServiceProtocol.HerdrReadiness,
        failure: HostServiceProtocol.HerdrSetupFailure?, detail: String?
    ) async throws -> HerdrSetupReport {
        let unrecognized = state == .unrecognized || phase == .unrecognized || failure == .unrecognized
        guard let reason = HerdrUnreadiness(state) else {
            if let welcome = try? await hostServiceInfo() { _ = try await welcomeAfterHerdrBecameReady(welcome) }
            return HerdrSetupReport(.ready, hasUnrecognizedValue: unrecognized)
        }
        let activity: HerdrSetupActivity = switch phase {
        case .idle, .done, .unrecognized: .idle
        case .installing: .installing
        case .starting: .starting
        case .failed: .failed(Self.failure(failure), detail: detail)
        }
        return HerdrSetupReport(.notReady(reason, activity), hasUnrecognizedValue: unrecognized)
    }

    private static func failure(_ wire: HostServiceProtocol.HerdrSetupFailure?) -> HerdrSetupFailure {
        switch wire {
        case .network: .network
        case .verification: .verification
        case .permission: .permission
        case .unsupportedSystem: .unsupportedSystem
        case .startFailed: .startFailed
        case .timeout: .timeout
        case .other, .unrecognized, nil: .other
        }
    }
}
