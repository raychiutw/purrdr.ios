import Foundation
import PurrdrCore

/// 從 app 管理主機服務(#290):`host_service.status`／`update`／`set_auto_update`／`set_channel`。
/// 查狀態與更新在低於最低版本的主機也送(`HostServiceRequirement.canUpdateFromApp`),太舊的主機才更新得了;
/// 其他管理指令與所有功能一樣要求最低版本。不能送的丟 `hostServiceUpdateRequired`。
extension HTTPSHostConnection: HostServiceManaging {
    public func hostServiceUpdateStatus() async throws -> HostServiceUpdateStatus {
        let reply = try await sendManagement(belowMinimum: true) { .hostServiceStatus(.init(requestId: $0)) }
        guard case .hostServiceStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return HostServiceUpdateStatus(
            installedVersion: result.installedVersion, latestVersion: result.latestVersion, latestError: result.latestError,
            updateAvailable: result.updateAvailable, autoUpdate: result.autoUpdate,
            channel: result.channel.flatMap { HostUpdateChannel(rawValue: $0.rawValue) },
            lastUpdate: result.lastUpdate.map { HostServiceLastUpdate(checkedAtText: $0.checkedAt, result: $0.result) },
            rolledBack: result.rolledBack)
    }

    public func updateHostService() async throws -> HostServiceUpdateStart {
        let reply = try await sendManagement(belowMinimum: true) { .hostServiceUpdate(.init(requestId: $0)) }
        guard case .hostServiceUpdateResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        switch result.outcome {
        case .started: return .started(from: result.fromVersion, to: result.toVersion)
        case .upToDate: return .upToDate(version: result.toVersion)
        // 不認得的結果:無從得知有沒有開始更新，當成讀不懂的回應。
        case .unrecognized: throw HostServiceError.unexpectedResponse
        }
    }

    public func setHostServiceAutoUpdate(_ enabled: Bool) async throws -> Bool {
        let reply = try await sendManagement { .hostServiceSetAutoUpdate(.init(requestId: $0, enabled: enabled)) }
        guard case .hostServiceSetAutoUpdateResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return result.autoUpdate
    }

    /// 主機沒宣告 `update_channel` 時不送(舊版主機會回 `invalid_message`),要求更新主機服務。
    public func setHostServiceChannel(_ channel: HostUpdateChannel) async throws -> HostUpdateChannel {
        try await requireHostService(.hostServiceManagement)
        let welcome = try await hostServiceInfo()
        guard welcome.features?.contains("update_channel") == true else {
            throw HostServiceError.hostServiceUpdateRequired(.updateChannel, installedVersion: welcome.hostServiceVersion)
        }
        let wire: HostServiceProtocol.HostServiceChannel = channel == .beta ? .beta : .stable
        let reply = try await sendManagement { .hostServiceSetChannel(.init(requestId: $0, channel: wire)) }
        guard case .hostServiceSetChannelResult(let result) = reply,
            let confirmed = HostUpdateChannel(rawValue: result.channel.rawValue)
        else { throw HostServiceError.unexpectedResponse }
        return confirmed
    }

    public func reconnectForHostServiceVersion() async throws -> String? {
        await disconnect()
        return try await withDeadline(HostCommandDeadline.standard) { try await self.hostServiceVersion() }
    }

    public func hostServiceFeatures() async throws -> [String]? {
        try await hostServiceInfo().features
    }

    /// 查狀態與更新的版本檢查:只要主機服務有這兩個指令就放行。
    private func requireUpdatableHostService() async throws {
        let installed = try await hostServiceVersion()
        guard HostServiceRequirement.canUpdateFromApp(installedVersion: installed) else {
            throw HostServiceError.hostServiceUpdateRequired(.hostServiceManagement, installedVersion: installed)
        }
    }

    /// 送出管理指令。預設與其他功能一樣要求最低版本;`belowMinimum` 只給查狀態與更新用。
    private func sendManagement(
        belowMinimum: Bool = false, _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        if belowMinimum {
            try await requireUpdatableHostService()
        } else {
            try await requireHostService(.hostServiceManagement)
        }
        return try await withDeadline(HostCommandDeadline.standard) { try await self.send(make) }
    }
}
