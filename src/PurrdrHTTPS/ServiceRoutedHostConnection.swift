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

    public func readSnapshot() async throws -> HostSnapshot { try await hostService.readSnapshot() }

    public func herdrVersion() async throws -> String { try await hostService.herdrVersion() }

    public func hostServiceID() async throws -> String? { try await hostService.hostServiceID() }

    public func subscribeToEvents(_ subscriptions: [EventSubscription]) async throws -> AsyncThrowingStream<HerdrEvent, any Error> {
        try await hostService.subscribeToEvents(subscriptions)
    }

    /// Pane 終端機走主機服務(#756);主機服務缺失或太舊時丟錯誤，不退回 SSH 的終端機指令。
    public func openPaneTerminal(target: String, columns: Int, rows: Int, takeover: Bool) async throws -> PaneTerminalConnection {
        try await hostService.openPaneTerminal(target: target, columns: columns, rows: rows, takeover: takeover)
    }

    public func beginQuickDisconnectDetection() async {
        await base.beginQuickDisconnectDetection()
        await hostService.beginQuickDisconnectDetection()
    }

    public func endQuickDisconnectDetection() async {
        await base.endQuickDisconnectDetection()
        await hostService.endQuickDisconnectDetection()
    }

    public func disconnect() async {
        await base.disconnect()
        await hostService.disconnect()
    }
}
