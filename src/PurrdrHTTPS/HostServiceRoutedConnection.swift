import Foundation
import PurrdrCore

/// SSH 主機的連線,但 Pane 終端機走主機服務(ADR-0018、#756);其他操作仍轉給 SSH 的 `base`。
public struct HostServiceRoutedConnection: ForwardingHostConnection {
    public let base: any HostConnection
    private let service: any HostConnection

    public init(base: any HostConnection, service: any HostConnection) {
        self.base = base
        self.service = service
    }
}
