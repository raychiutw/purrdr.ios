import Foundation

/// 一支已配對裝置目前連到主機的傳輸(主機服務 `connected_transports`,#1221)。
/// `https` 不一定是 Tailscale:舊版 SSH 橋接連到新主機時主機分不出來,也會標成 `https`。認不得的值保留原字串。
public enum ConnectedTransport: Sendable, Equatable, Hashable {
    case https
    case ssh
    case relay
    case unknown(String)

    public init(_ wire: String) {
        switch wire {
        case "https": self = .https
        case "ssh": self = .ssh
        case "relay": self = .relay
        default: self = .unknown(wire)
        }
    }
}

public enum PairedDeviceLastConnection: Sendable, Equatable {
    case unknown
    case never
    case at(Date)
}

/// 一支和這台主機完成連線配對的裝置(#291;不是推播配對的通知裝置)。
public struct PairedDeviceRecord: Sendable, Equatable, Identifiable {
    /// 主機服務給的裝置識別碼。
    public let id: String
    /// 配對時 app 給的裝置名稱。
    public let name: String
    /// 配對成唯讀。
    public let isReadOnly: Bool
    public let pairedAt: Date
    /// 是發出請求的這支裝置。
    public let isCurrentDevice: Bool
    /// 目前連線的傳輸(照主機給的順序)。`nil` 是舊主機不知道;空陣列是目前沒有連線。
    public let connectedTransports: [ConnectedTransport]?
    public let lastConnection: PairedDeviceLastConnection
    public let authorizedTransport: ConnectedTransport?

    public init(
        id: String, name: String, isReadOnly: Bool, pairedAt: Date, isCurrentDevice: Bool,
        connectedTransports: [ConnectedTransport]? = nil, lastConnection: PairedDeviceLastConnection = .unknown,
        authorizedTransport: ConnectedTransport? = nil
    ) {
        self.lastConnection = lastConnection
        self.authorizedTransport = authorizedTransport
        self.connectedTransports = connectedTransports
        self.id = id
        self.name = name
        self.isReadOnly = isReadOnly
        self.pairedAt = pairedAt
        self.isCurrentDevice = isCurrentDevice
    }

    public var isConnected: Bool { connectedTransports?.isEmpty == false }
}

/// 列出與撤銷主機上已配對的裝置(主機服務 `devices.list`／`devices.revoke`)。
public protocol PairedDevicesManaging: Sendable {
    /// 依配對先後;不含已撤銷的。
    func pairedDevices() async throws -> [PairedDeviceRecord]
    /// 撤銷別支裝置(主機拒絕撤銷自己);已撤銷的再撤銷也成功，不認得的丟 `HostServiceError.deviceUnknown`。
    func revokePairedDevice(_ id: String) async throws
    /// 這支裝置配對成唯讀(不能撤銷)。
    func isReadOnlyDevice() async throws -> Bool
}
