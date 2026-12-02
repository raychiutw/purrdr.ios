import Foundation
import PurrdrCore

/// SSH 主機的聊天操作改走主機服務(ADR-0018、#755):其餘操作仍走 `base`(SSH)。
public struct ChatRoutedHostConnection: ForwardingHostConnection {
    public let base: any HostConnection
    /// 同一台主機的主機服務連線(SSH 橋接)。
    public let chat: any HostConnection

    public init(base: any HostConnection, chat: any HostConnection) {
        self.base = base
        self.chat = chat
    }
}
