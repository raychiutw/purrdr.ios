import Foundation
import PurrdrCore

/// 從 app 管理主機服務(#290):`host_service.status`／`update`／`set_auto_update`。主機服務 0.7.0 起才有，
/// 更舊的不送出、丟 `hostServiceUpdateRequired`。
extension HTTPSHostConnection: HostServiceManaging {
    public func hostServiceUpdateStatus() async throws -> HostServiceUpdateStatus {
        let reply = try await sendManagement { .hostServiceStatus(.init(requestId: $0)) }
        guard case .hostServiceStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        return HostServiceUpdateStatus(
            installedVersion: result.installedVersion, latestVersion: result.latestVersion, latestError: result.latestError,
            updateAvailable: result.updateAvailable, autoUpdate: result.autoUpdate,
            channel: result.channel.flatMap { HostUpdateChannel(rawValue: $0.rawValue) },
            lastUpdate: result.lastUpdate.map { HostServiceLastUpdate(checkedAtText: $0.checkedAt, result: $0.result) },
            rolledBack: result.rolledBack)
    }

    public func updateHostService() async throws -> HostServiceUpdateStart {
        let reply = try await sendManagement { .hostServiceUpdate(.init(requestId: $0)) }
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

    private func sendManagement(
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        try await requireHostService(.hostServiceManagement)
        return try await withDeadline(HostCommandDeadline.standard) { try await self.send(make) }
    }
}
