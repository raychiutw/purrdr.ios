import Foundation
import PurrdrCore

/// SSH 登入後換裝置權杖(ADR-0018):exec `purrdr-host-service ssh-pair`,不必掃 QR code。唯讀與撤銷規則與 HTTPS 配對相同。
public struct SSHHostServicePairing: Sendable {
    private let execute: SSHBridgeHostServiceTransport.Execute

    public init(execute: @escaping SSHBridgeHostServiceTransport.Execute) {
        self.execute = execute
    }

    /// `deviceName` 顯示在主機的裝置列表。
    public func pair(deviceName: String, readOnly: Bool = false) async throws -> PairedDevice {
        throw HostServiceError.unsupported("ssh-pair")
    }
}

/// SSH 主機的裝置權杖：權杖庫(iOS 是 Keychain)沒有就經 SSH 換一個存起來。同時要權杖只換一次。
public actor SSHHostServiceDeviceToken {
    private let host: UUID
    private let store: any DeviceTokenStore
    private let pairing: SSHHostServicePairing
    private let deviceName: String

    public init(host: UUID, store: any DeviceTokenStore, pairing: SSHHostServicePairing, deviceName: String) {
        self.host = host
        self.store = store
        self.pairing = pairing
        self.deviceName = deviceName
    }

    public func token() async throws -> String {
        throw HostServiceError.notPaired
    }
}
