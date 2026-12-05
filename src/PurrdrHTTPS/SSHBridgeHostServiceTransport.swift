import Foundation
import PurrdrCore

/// SSH 橋接 adapter(ADR-0018):以 SSH exec 執行 `purrdr-host-service bridge`,在它的 stdin／stdout 上跑同一份 WebSocket 協定。
/// 主機身分確認、登入與 SSH 層的斷線偵測都留在 SSH 通道;這裡只多一層 WebSocket 框架。
public struct SSHBridgeHostServiceTransport: HostServiceTransport {
    /// 在主機上執行指令(SSH 通道的 `execute`)。
    public typealias Execute = @Sendable (String) async throws -> any ExecSession

    private let execute: Execute
    private let upgradeTimeout: Duration
    private let sleep: Sleep

    /// - Parameter upgradeTimeout: 等橋接回 WebSocket 升級回應的上限(與 HTTPS 握手的逾時相同)。
    public init(execute: @escaping Execute, upgradeTimeout: Duration = .seconds(15), sleep: @escaping Sleep = Sleeping.task) {
        self.execute = execute
        self.upgradeTimeout = upgradeTimeout
        self.sleep = sleep
    }

    public func open(bearerToken: String) async throws -> any WebSocketSession {
        let bridge = try await execute(HostServiceCommand.bridge)
        return try await BridgedWebSocket.upgrade(over: bridge, bearerToken: bearerToken, timeout: upgradeTimeout, sleep: sleep)
    }
}

