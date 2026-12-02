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

/// SSH 執行主機服務指令失敗(升級或換權杖之前就結束)。
public enum HostServiceBridgeError: Error, Equatable, Sendable {
    /// 主機上找不到主機服務(沒裝)。
    case notInstalled
    /// 主機服務太舊，不認得這個子命令。
    case updateRequired
    /// `ssh-pair` 在期限內沒有結果(沒有存任何權杖)。
    case pairingTimedOut
    /// 其他失敗：結束碼與 stderr 的開頭(給開發者看)。
    case failed(exitCode: Int32, message: String)
}
