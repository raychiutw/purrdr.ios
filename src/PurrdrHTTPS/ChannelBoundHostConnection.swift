import Foundation
import PurrdrCore

/// SSH 主機的連線(#783、ADR-0018):所有操作都是主機服務(經 SSH 橋接的 `HTTPSHostConnection`),
/// 這一層只多接上 SSH 通道的生命週期——keepalive 的快速偵測與關閉——因為橋接的資料就走在那條通道上。
///
/// 主機服務沒裝、太舊或連不上時不退回 SSH:錯誤原樣丟出,由畫面提示安裝或更新。
public struct ChannelBoundHostConnection: ForwardingHostConnection {
    /// 通道的生命週期動作(正式是 `HostChannel` 的同名方法)。
    public struct Lifecycle: Sendable {
        public var beginQuickDisconnectDetection: @Sendable () async -> Void
        public var endQuickDisconnectDetection: @Sendable () async -> Void
        public var disconnect: @Sendable () async -> Void
        /// 使用者明確重試(#831):讓通道在取消 Tailscale 重新驗證後再撥號。
        public var allowTailscaleCheckRetry: @Sendable () async -> Void

        public init(
            beginQuickDisconnectDetection: @escaping @Sendable () async -> Void,
            endQuickDisconnectDetection: @escaping @Sendable () async -> Void,
            disconnect: @escaping @Sendable () async -> Void,
            allowTailscaleCheckRetry: @escaping @Sendable () async -> Void = {}
        ) {
            self.beginQuickDisconnectDetection = beginQuickDisconnectDetection
            self.endQuickDisconnectDetection = endQuickDisconnectDetection
            self.disconnect = disconnect
            self.allowTailscaleCheckRetry = allowTailscaleCheckRetry
        }
    }

    /// 同一台主機的主機服務連線(SSH 橋接)。
    public let base: any HostConnection
    let lifecycle: Lifecycle

    public init(hostService: any HostConnection, lifecycle: Lifecycle) {
        base = hostService
        self.lifecycle = lifecycle
    }

    public func beginQuickDisconnectDetection() async {
        await lifecycle.beginQuickDisconnectDetection()
        await base.beginQuickDisconnectDetection()
    }

    public func endQuickDisconnectDetection() async {
        await lifecycle.endQuickDisconnectDetection()
        await base.endQuickDisconnectDetection()
    }

    public func disconnect() async {
        await lifecycle.disconnect()
        await base.disconnect()
    }

    public func allowTailscaleCheckRetry() async {
        await lifecycle.allowTailscaleCheckRetry()
        await base.allowTailscaleCheckRetry()
    }
}
