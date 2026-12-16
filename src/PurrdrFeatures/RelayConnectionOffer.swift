import PurrdrCore

/// 既有主機的中繼連線入口規則(#1375):中繼的設定與換金鑰完全獨立,不經 HTTPS／SSH(不呼叫 `relay.access`)。
enum RelayConnectionOffer {
    /// 這台主機有中繼那一組:可以換中繼服務或重新配對。
    static func canReplace(_ host: HostConfiguration) -> Bool { host.connections.contains { $0.connection.method == .relay } }

    /// 「新增連線方式」要不要提供中繼:這台主機還沒有中繼那一組、這支手機有中繼服務清單。
    static func canOfferWhenAdding(_ host: HostConfiguration, hasRelayServices: Bool) -> Bool {
        hasRelayServices && !canReplace(host)
    }
}
