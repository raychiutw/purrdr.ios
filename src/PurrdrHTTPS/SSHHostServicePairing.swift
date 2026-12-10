import Foundation
import PurrdrCore

/// SSH 登入後換裝置權杖(ADR-0018):exec `purrdr-host-service ssh-pair`,不必掃 QR code。唯讀與撤銷規則與 HTTPS 配對相同。
public struct SSHHostServicePairing: Sendable {
    private let execute: SSHBridgeHostServiceTransport.Execute
    private let timeout: Duration
    private let sleep: Sleep

    /// - Parameter timeout: 等 `ssh-pair` 結果的上限;到了以 `HostServiceBridgeError.pairingTimedOut` 失敗。
    public init(execute: @escaping SSHBridgeHostServiceTransport.Execute, timeout: Duration = .seconds(15), sleep: @escaping Sleep = Sleeping.task) {
        self.execute = execute
        self.timeout = timeout
        self.sleep = sleep
    }

    /// `deviceName` 顯示在主機的裝置列表;名稱經 stdin 傳，不經 shell 引號。
    public func pair(deviceName: String, readOnly: Bool = false) async throws -> PairedDevice {
        let request = try JSONEncoder().encode(
            HostServiceProtocol.SshPairRequest(deviceName: deviceName, readOnly: readOnly ? true : nil))
        let session = try await execute(HostServiceCommand.sshPair)
        let (timeout, sleep) = (timeout, sleep)
        return try await withThrowingTaskGroup(of: PairedDevice.self) { group in
            group.addTask { try await Self.exchange(request, over: session) }
            group.addTask {
                try await sleep(timeout)
                throw HostServiceBridgeError.pairingTimedOut
            }
            do {
                guard let paired = try await group.next() else { throw HostServiceError.unexpectedResponse }
                group.cancelAll()
                return paired
            } catch {
                group.cancelAll()
                // 卡住的 ssh-pair:關掉 exec,讀取端才會結束。
                await session.close()
                throw error
            }
        }
    }

    private static func exchange(_ request: Data, over session: any ExecSession) async throws -> PairedDevice {
        var stdout = Data()
        var stderr = Data()
        var exitCode: Int32?
        do {
            try await session.write(request)
            await session.closeStdin()
            for try await output in session.output {
                switch output {
                case .stdout(let data): stdout.append(data)
                case .stderr(let data): stderr.append(data)
                case .exit(let code, _): exitCode = code
                }
            }
        } catch {
            await session.close()
            throw error
        }
        await session.close()
        if let paired = try? JSONDecoder().decode(HostServiceProtocol.PairResponse.self, from: stdout) {
            return PairedDevice(deviceID: paired.deviceId, deviceToken: paired.deviceToken, readOnly: paired.readOnly)
        }
        if let message = try? JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: stdout),
           case .errorMessage(let error) = message {
            throw HTTPSHostConnection.error(for: error)
        }
        if exitCode == 0 || exitCode == nil { throw HostServiceError.unexpectedResponse }
        throw BridgedWebSocket.exitError(exitCode, stderr: String(decoding: stderr, as: UTF8.self))
    }
}

/// SSH 主機的裝置權杖：權杖庫(iOS 是 Keychain)沒有就經 SSH 換一個存起來。同時要權杖只換一次。
///
/// 權杖被拒(撤銷)後不自動重換:撤銷是使用者的決定，重新配對由上層明確觸發。
public actor SSHHostServiceDeviceToken {
    private let host: UUID
    private let connection: ConnectionID
    private let store: any DeviceTokenStore
    private let pairing: SSHHostServicePairing
    private let deviceName: String
    private var pairingInFlight: Task<String, any Error>?

    /// - Parameter connection: 這把權杖屬於哪一組連線方式(預設是主機的舊式識別,也就是只有一組連線的舊資料)。
    public init(
        host: UUID, connection: ConnectionID? = nil, store: any DeviceTokenStore, pairing: SSHHostServicePairing, deviceName: String
    ) {
        self.host = host
        self.connection = connection ?? .legacy(for: host)
        self.store = store
        self.pairing = pairing
        self.deviceName = deviceName
    }

    public func token() async throws -> String {
        if let stored = try store.deviceToken(for: host, connection: connection) { return stored }
        if let pairingInFlight { return try await pairingInFlight.value }
        let pairing = Task { [pairing, deviceName] in try await pairing.pair(deviceName: deviceName).deviceToken }
        pairingInFlight = pairing
        defer { pairingInFlight = nil }
        let token = try await pairing.value
        try store.setDeviceToken(token, for: host, connection: connection)
        return token
    }
}
