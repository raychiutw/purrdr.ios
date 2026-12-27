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
                // 有其他來源時清單照回,herdr 好不好要看欄位。
                if let reason = try await readSnapshot().herdrUnreadiness { return HerdrSetupReport(.notReady(reason, .idle)) }
                return HerdrSetupReport(.ready)
            }
            let (reply, session) = try await sendHerdrSetup { .herdrSetupStatus(.init(requestId: $0)) }
            guard case .herdrSetupStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
            return report(
                phase: result.phase, state: result.herdrState, failure: result.failure, detail: result.detail, from: session)
        } catch HostServiceError.herdrUnavailable(let reason) {
            return HerdrSetupReport(.notReady(reason, .idle))
        }
    }

    public func startHerdrSetup() async throws -> HerdrSetupReport {
        let (reply, session) = try await sendHerdrSetup { .herdrSetup(.init(requestId: $0)) }
        guard case .herdrSetupResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return report(
            phase: result.phase, state: result.herdrState, failure: result.failure, detail: result.detail, from: session)
    }

    /// 整段(含撥號、握手與能力檢查)都在期限內;能力沒宣告就不送。
    private func sendHerdrSetup(
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> (reply: HostServiceProtocol.ServerMessage, session: HostServiceSession) {
        let sent = try await withinDeadline(HostCommandDeadline.standard) { connection in
            let welcome = try await connection.hostServiceInfo()
            guard HostServiceFeature.herdrSetup.isAdvertised(in: welcome.features) else {
                throw HostServiceError.hostServiceUpdateRequired(.herdrSetup, installedVersion: welcome.hostServiceVersion)
            }
            return try await connection.sendKeepingSession(make)
        }
        if case .errorMessage(let message) = sent.reply { throw HTTPSHostConnection.error(for: message) }
        return sent
    }

    private func report(
        phase: HostServiceProtocol.HerdrSetupPhase, state: HostServiceProtocol.HerdrReadiness,
        failure: HostServiceProtocol.HerdrSetupFailure?, detail: String?, from session: HostServiceSession
    ) -> HerdrSetupReport {
        let unrecognized = state == .unrecognized || phase == .unrecognized || failure == .unrecognized
        guard let reason = HerdrUnreadiness(state) else {
            noteHerdr(nil, from: session)
            return HerdrSetupReport(.ready, hasUnrecognizedValue: unrecognized)
        }
        noteHerdr(reason, from: session)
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
