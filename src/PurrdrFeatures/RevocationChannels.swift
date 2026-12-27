import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH

/// 撤銷管道(#1383):各種連線方式「怎麼開一條臨時連線、請主機撤銷這支裝置的權杖」,由 `CredentialAdapters.standard` 注入 adapter。
/// 工作可取消(取消時關掉臨時連線),期限由模組的執行器管。刪除主機時(`credential.cleanup`)同一條連線先清理再撤銷:
/// 推播配對移除(`push.remove` 與後台撤銷)、還原用密碼加進主機的公鑰。
@MainActor
struct RevocationChannels {
    let environment: RevocationEnvironment

    // MARK: HTTPS

    func https(_ credential: RetiringCredential) -> RevocationPlan {
        guard let address = credential.via.hostService else { return .unavailable(.noRevocationPath) }
        guard let token = credential.token else { return .notNeeded(.revoked) }
        let host = credential.slot.host
        let pairing = environment.hostService.pairing
        let recorder = environment.traffic.recorder(for: host)
        if credential.isPendingApproval {
            return .attempt({ _ in try await pairing.discardPending(address: address, deviceToken: token, traffic: recorder) })
        }
        let pushService = environment.pushService
        let pairingKeyHash = pushService?.pairingKeyHash(forHost: host.uuidString)
        guard credential.cleanup != nil, let pushService, let pairingKeyHash,
            let connection = environment.hostService.makeConnection(
                address, .fixed(token, ref: ConnectionRef(slot: credential.slot, method: .https))) as? HTTPSHostConnection
        else {
            return .attempt({ _ in try await pairing.revoke(address: address, deviceToken: token, traffic: recorder) })
        }
        connection.attachTraffic(recorder)
        return .attempt({ _ in
            try await Self.disconnecting(connection) {
                await Self.forgetPush(pushService, keyHash: pairingKeyHash, connection: connection)
                await connection.disconnect()
                try await pairing.revoke(address: address, deviceToken: token, traffic: recorder)
            }
        })
    }

    // MARK: 中繼

    /// 以給定的中繼位址與 app 金鑰(明確給的放記憶體、不讀 Keychain;沒給才讀這台主機存的)、用要撤銷的那把權杖送 `device.revoke_self`。
    /// 連線不經撥號閘門(撤銷連線自己不被擋)。沒有中繼執行設定或沒有金鑰時沒有管道。
    func relay(_ credential: RetiringCredential) -> RevocationPlan {
        guard let relay = credential.via.relay else { return .unavailable(.noRevocationPath) }
        let access = environment.hostService
        let host = credential.slot.host
        guard var runtime = access.relayRuntime else { return .unavailable(.noRevocationPath) }
        let key = credential.attachments.relayAppKey ?? ((try? access.relayAppKeys.appKey(for: host)) ?? nil)
        guard let key, !key.isEmpty else { return .unavailable(.noRevocationPath) }
        guard let token = credential.token else { return .notNeeded(.revoked) }
        let keys = InMemoryRelayAppKeyStore()
        guard (try? keys.setAppKey(key, for: host)) != nil else { return .unavailable(.noRevocationPath) }
        runtime.appKeys = keys
        guard let connection = runtime.connectionFactory(appVersion: access.appVersion)(
            relay, .fixed(token, ref: ConnectionRef(slot: credential.slot, method: .relay))) as? HTTPSHostConnection
        else { return .unavailable(.noRevocationPath) }
        let pushService = environment.pushService
        let pairingKeyHash = credential.cleanup != nil ? pushService?.pairingKeyHash(forHost: host.uuidString) : nil
        connection.attachTraffic(environment.traffic.recorder(for: host))
        return .attempt({ _ in
            try await Self.disconnecting(connection) {
                if let pushService, let pairingKeyHash { await Self.forgetPush(pushService, keyHash: pairingKeyHash, connection: connection) }
                _ = try await HostServiceDeviceRevokeSelf(connection: connection).revoke()
            }
        })
    }

    // MARK: SSH

    /// SSH 主機沒有位址可直接呼叫撤銷:用那組的權杖經臨時橋接連線,請主機撤銷「這支裝置自己」(`device.revoke_self`)。
    /// 刪除主機時同一條連線先移除推播配對、還原公鑰,最後才撤銷。取消(期限到)時立刻關掉臨時連線;
    /// 連不上、主機服務太舊都丟錯(模組標成孤兒:主機端「已配對裝置」可能留一筆,使用者可自行撤銷)。
    func ssh(_ credential: RetiringCredential) -> RevocationPlan {
        let configuration = credential.singleConfiguration
        guard let settings = configuration.ssh else { return .unavailable(.noRevocationPath) }
        let host = credential.slot.host
        let token = credential.token
        let cleanup = credential.cleanup
        let pushService = environment.pushService
        let pairingKeyHash = cleanup != nil ? pushService?.pairingKeyHash(forHost: host.uuidString) : nil
        let restores = cleanup?.restoresDeviceKey == true
        // 沒有權杖、也不用還原公鑰:只剩後台的推播配對要撤銷(不開任何連線)。
        if token == nil, !restores {
            guard let pairingKeyHash, let pushService else { return .notNeeded(.revoked) }
            return .attempt({ _ in
                await MainActor.run { pushService.finishForgetting(keyHash: pairingKeyHash, installer: nil) }.value
            })
        }
        let base = temporaryChannel(configuration, settings: settings, secret: credential.secret)
        let channel = configuration.operatingSystem?.channel(base) ?? OperatingSystemDetectingChannel(base) { _ in }
        guard let connection = bridgeConnection(configuration, channel: channel, deviceToken: token) else {
            return .unavailable(.noRevocationPath)
        }
        let deviceKey = environment.credentials.deviceKey
        let diagnostics = environment.diagnostics
        let isWindows = configuration.operatingSystem == .windows
        // 工作做不完(期限到被取消)時仍要告訴使用者手動清除:先放最壞情況,還原成功才清掉。
        let sink = RevocationSink(
            deviceKeyLeftBehind: restores ? Self.leftBehind(deviceKey: deviceKey, host: configuration, isWindows: isWindows) : nil)
        let revokesOwnToken = token != nil
        return .attempt({ sink in
            try await Self.disconnecting(connection, also: base) {
                if let pushService, let pairingKeyHash { await Self.forgetPush(pushService, keyHash: pairingKeyHash, connection: connection) }
                if restores {
                    sink.deviceKeyLeftBehind = await Self.restoreKey(
                        connection: connection, deviceKey: deviceKey, host: configuration, isWindows: isWindows, diagnostics: diagnostics)
                }
                if revokesOwnToken {
                    _ = try await HostServiceDeviceRevokeSelf(connection: connection).revoke()
                } else {
                    // 臨時配對取得的權杖用完就撤銷(#871),失敗只寫診斷紀錄。
                    do { _ = try await HostServiceDeviceRevokeSelf(connection: connection).revoke() } catch {
                        await diagnostics.error("Couldn’t revoke the temporary pairing on host \(host): \(error)")
                    }
                }
            }
        }, sink: sink)
    }

    // MARK: 共用

    /// 移除這台主機上的推播配對(經這條連線)並撤銷後台配對。本機配對紀錄由 `HostsModel` 的本機清除處負責,這裡只做主機端與後台。
    private static func forgetPush(_ pushService: PushService, keyHash: String, connection: HTTPSHostConnection) async {
        let task = await MainActor.run {
            pushService.finishForgetting(keyHash: keyHash, installer: pushService.hostServiceInstaller(connection: connection))
        }
        await task.value
    }

    /// 做完或被取消都關掉臨時連線。
    private static func disconnecting(
        _ connection: HTTPSHostConnection, also base: (any HostChannel)? = nil, _ body: @Sendable () async throws -> Void
    ) async throws {
        do {
            try await withTaskCancellationHandler {
                try await body()
            } onCancel: {
                Task { await connection.disconnect(); await base?.disconnect() }
            }
        } catch {
            await connection.disconnect()
            await base?.disconnect()
            throw error
        }
        await connection.disconnect()
        await base?.disconnect()
    }

    /// 臨時連線:刪除主機會關閉它原本的連線,所以另開一條不放進 adapter 的。
    private func temporaryChannel(
        _ host: HostConfiguration, settings: HostConfiguration.SSHSettings, secret: HostSecret?
    ) -> any HostChannel {
        let provider = environment.credentials.provider(
            method: host.connectionMethod, authentication: host.authentication, hostID: nil, entered: secret)
        let channel = environment.makeChannel(settings.endpoint, settings.hostKeyPin, provider)
        environment.traffic.wire(channel, hostID: host.id)
        return channel
    }

    /// 經主機服務(SSH 橋接)的連線:測試替身優先;否則用讀出的權杖,沒有權杖就在臨時通道上配對(只放記憶體,主機已從清單刪除)。
    private func bridgeConnection(
        _ host: HostConfiguration, channel: any HostChannel, deviceToken: String?
    ) -> HTTPSHostConnection? {
        if let makeBridgeConnection = environment.hostService.makeBridgeConnection {
            return SSHBridgeTarget(host).map { makeBridgeConnection($0, channel) } as? HTTPSHostConnection
        }
        let execute: SSHBridgeHostServiceTransport.Execute = { try await channel.execute($0) }
        let token: @Sendable () async throws -> String?
        if let deviceToken {
            token = { deviceToken }
        } else {
            let pairedToken = SSHHostServiceDeviceToken(
                host: host.id, store: InMemoryDeviceTokenStore(), pairing: SSHHostServicePairing(execute: execute),
                deviceName: environment.hostService.deviceName)
            token = { try await pairedToken.token() }
        }
        return HTTPSHostConnection(
            transport: SSHBridgeHostServiceTransport(execute: execute), deviceToken: token, appVersion: environment.hostService.appVersion)
    }

    /// 還原公鑰:送 `authorized_key.restore`;還原掉或不需要回 `nil`,不能還原、逾時或失敗時回傳要使用者手動清除的資料。
    private static func restoreKey(
        connection: HTTPSHostConnection, deviceKey: any DeviceKey, host: HostConfiguration, isWindows: Bool, diagnostics: DiagnosticLog
    ) async -> DeviceKeyLeftBehind? {
        let publicKey: SSHPublicKey
        do { publicKey = try deviceKey.publicKey() } catch {
            diagnostics.error("Couldn’t read this device’s key to remove it from host \(host.id): \(error)")
            return nil
        }
        let platforms: [AuthorizedKeyCommand.Platform]
        do {
            let outcome = try await withTimeout(restoreTimeLimit) {
                try await HostServiceDeviceKeyRestore(connection: connection).restore(publicKey)
            }
            switch outcome {
            case .restoredAdministratorsPending:
                platforms = [.windowsAdministrator]
            case .administratorsPending:
                platforms = [.windows, .windowsAdministrator]
            case .restored, .notInstalledByPurrdr, .alreadyRemoved, .nothingChanged:
                return nil
            }
            diagnostics.error("Host \(host.id): \(DeviceKeyRestoreText.message(for: outcome))")
        } catch {
            diagnostics.error("Couldn’t remove this device’s key from host \(host.id): \(DeviceKeyRestoreText.message(for: error))")
            platforms = isWindows ? [.windows, .windowsAdministrator] : [.macOSAndLinux]
        }
        return DeviceKeyLeftBehind(
            hostName: host.name, command: platforms.map { AuthorizedKeyCommand.command(removing: publicKey, on: $0) }.joined(separator: "\n"))
    }

    /// 最壞情況的提示(還原做不完時用):依作業系統列出手動清除的指令。
    private static func leftBehind(deviceKey: any DeviceKey, host: HostConfiguration, isWindows: Bool) -> DeviceKeyLeftBehind? {
        guard let publicKey = try? deviceKey.publicKey() else { return nil }
        let platforms: [AuthorizedKeyCommand.Platform] = isWindows ? [.windows, .windowsAdministrator] : [.macOSAndLinux]
        return DeviceKeyLeftBehind(
            hostName: host.name, command: platforms.map { AuthorizedKeyCommand.command(removing: publicKey, on: $0) }.joined(separator: "\n"))
    }

    /// 還原公鑰(含配對與撥號)的時限。
    private static let restoreTimeLimit: Duration = .seconds(15)

    private struct RestoreTimedOut: Error {}

    private static func withTimeout<Result: Sendable>(
        _ limit: Duration, _ work: @escaping @Sendable () async throws -> Result
    ) async throws -> Result {
        try await withThrowingTaskGroup(of: Result.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw RestoreTimedOut()
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }
}
