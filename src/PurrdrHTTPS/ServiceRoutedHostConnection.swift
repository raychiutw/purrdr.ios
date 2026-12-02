import Foundation
import PurrdrCore

/// SSH 主機的連線:Agent 列表、事件與主機狀態經主機服務(SSH 橋接),其餘操作仍走舊路徑(#754、ADR-0018)。
public struct ServiceRoutedHostConnection: ForwardingHostConnection {
    public let base: any HostConnection
    let hostService: any HostConnection

    public init(legacy: any HostConnection, hostService: any HostConnection) {
        base = legacy
        self.hostService = hostService
    }
}
