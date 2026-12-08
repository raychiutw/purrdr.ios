import Foundation
import PurrdrCore

/// 推播外掛安裝的主機服務實作(#265):經 HTTPS 連線送 `push.status`／`push.install`／`push.remove`／`push.update_muted`
/// (主機服務 0.6.0 起)。
///
/// 主機服務以本機使用者身分執行 herdr,多裝置規則與 SSH 實作相同。改靜音清單只改主機上的配對檔、不碰外掛，
/// 所以不需要記住密鑰,app 重開後也能改。
public struct HostServicePushPluginInstaller: PushPluginInstalling {
    let connection: HTTPSHostConnection
    let deviceID: PushDeviceID

    public init(connection: HTTPSHostConnection, deviceID: PushDeviceID) {
        self.connection = connection
        self.deviceID = deviceID
    }

    public func status() async throws -> PushPluginStatus {
        try await requirePush()
        let deviceID = deviceID.rawValue
        let reply = try await request(HostCommandDeadline.standard, failure: PushPluginError.pluginListFailed) {
            .pushStatus(.init(requestId: $0, deviceId: deviceID))
        }
        guard case .pushStatusResult(let result) = reply else { throw HostServiceError.unexpectedResponse }
        let features = try await connection.hostServiceInfo().features
        let supportsPreview = HostServiceFeature.pushPreview.isAdvertised(in: features)
        let supportsShellDone = HostServiceFeature.pushShellDone.isAdvertised(in: features)
        return PushPluginStatus(
            user: nil, isPaired: result.paired, pluginInstalled: result.pluginInstalled, otherPairedDevices: result.otherDevices,
            supportsPreview: supportsPreview, includePreview: supportsPreview ? result.includePreview : nil,
            keyHash: result.keyHash,
            supportsShellDone: supportsShellDone, notifyShellDone: supportsShellDone ? result.notifyShellDone : nil)
    }

    public func install(_ pairing: PushPairingFile) async throws {
        try await requirePush()
        let deviceID = deviceID.rawValue
        // 只在開著時才帶(預設關,不帶欄位);主機服務不認得就不能開。
        if pairing.includePreview { try await requirePreview() }
        // 主機認得「指令完成」開關時一律明確帶出目前設定(重新配對不能悄悄變回預設的開);
        // 不認得時不帶欄位,要關閉就不能照辦。
        let supportsShellDone = HostServiceFeature.pushShellDone.isAdvertised(in: try await connection.hostServiceInfo().features)
        if !pairing.notifyShellDone, !supportsShellDone { try await requireShellDone() }
        let message = HostServiceProtocol.PushPairing(
            endpoint: pairing.endpoint.absoluteString, key: pairing.key.hex, muted: pairing.writableMuted,
            includePreview: pairing.includePreview ? true : nil,
            notifyShellDone: supportsShellDone ? pairing.notifyShellDone : nil)
        // 外掛還沒安裝時主機服務會 git clone,期限同 SSH 的下載。
        let reply = try await request(HostCommandDeadline.download, failure: PushPluginError.pluginInstallFailed) {
            .pushInstall(.init(requestId: $0, deviceId: deviceID, pairing: message))
        }
        guard case .pushInstallResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    public func remove() async throws {
        try await requirePush()
        let deviceID = deviceID.rawValue
        let reply = try await request(HostCommandDeadline.standard, failure: PushPluginError.pluginUninstallFailed) {
            .pushRemove(.init(requestId: $0, deviceId: deviceID))
        }
        guard case .pushRemoveResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    public func updateMuted(_ muted: Set<String>, includePreview: Bool?, notifyShellDone: Bool?) async throws {
        try await requirePush()
        if includePreview != nil { try await requirePreview() }
        if notifyShellDone != nil { try await requireShellDone() }
        let deviceID = deviceID.rawValue
        let muted = muted.sorted()
        let reply = try await request(HostCommandDeadline.standard, failure: PushPluginError.pluginListFailed) {
            .pushUpdateMuted(.init(requestId: $0, deviceId: deviceID, muted: muted, includePreview: includePreview, notifyShellDone: notifyShellDone))
        }
        guard case .pushUpdateMutedResult = reply else { throw HostServiceError.unexpectedResponse }
    }

    /// 主機服務沒宣告 `push_preview`(舊版)時不能設定「通知帶內容」。
    private func requirePreview() async throws {
        let welcome = try await connection.hostServiceInfo()
        guard HostServiceFeature.pushPreview.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.pushPreview, installedVersion: welcome.hostServiceVersion)
        }
    }

    /// 主機服務沒宣告 `push_shell_done`(舊版)時不能設定「指令完成」推播。
    private func requireShellDone() async throws {
        let welcome = try await connection.hostServiceInfo()
        guard HostServiceFeature.pushShellDone.isAdvertised(in: welcome.features) else {
            throw HostServiceError.hostServiceUpdateRequired(.pushShellDone, installedVersion: welcome.hostServiceVersion)
        }
    }

    private func requirePush() async throws {
        let installed = try await connection.hostServiceVersion()
        guard HostServiceRequirement.isSatisfied(by: installed) else {
            throw PushPluginError.hostServiceOutdated(installed: installed ?? "")
        }
    }

    /// 送出;主機服務的錯誤直接對應成這個操作的錯誤(`push_plugin_failed` → `failure`、`push_not_paired` → `notPaired`)。
    private func request(
        _ deadline: Duration, failure: @escaping @Sendable (String) -> PushPluginError,
        _ make: @escaping @Sendable (String) -> HostServiceProtocol.ClientMessage
    ) async throws -> HostServiceProtocol.ServerMessage {
        let connection = connection
        let reply = try await connection.withDeadline(deadline) { try await connection.sendKeepingErrors(make) }
        guard case .errorMessage(let error) = reply else { return reply }
        switch error.code {
        case .pushPluginFailed: throw failure(error.message)
        case .pushNotPaired: throw PushPluginError.notPaired
        default: throw HTTPSHostConnection.error(for: error)
        }
    }
}

extension HTTPSHostConnection: PushPluginInstallerProviding {
    public nonisolated func pushPluginInstallers() -> (@Sendable (PushDeviceID) -> any PushPluginInstalling)? {
        let connection = self
        return { deviceID in HostServicePushPluginInstaller(connection: connection, deviceID: deviceID) }
    }
}
