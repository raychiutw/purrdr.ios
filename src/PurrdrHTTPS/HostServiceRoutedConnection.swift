import Foundation
import PurrdrCore

/// SSH 主機的連線,但 Pane 終端機走主機服務(ADR-0018、#756);其他操作仍轉給 SSH 的 `base`。
public struct HostServiceRoutedConnection: ForwardingHostConnection {
    public let base: any HostConnection
    private let service: any HostConnection

    /// - Parameter service: 經 SSH 橋接連到主機服務的連線(撥號在第一次開終端機時)。
    public init(base: any HostConnection, service: any HostConnection) {
        self.base = base
        self.service = service
    }

    public func openPaneTerminal(target: String, columns: Int, rows: Int, takeover: Bool) async throws -> PaneTerminalConnection {
        try await service.openPaneTerminal(target: target, columns: columns, rows: rows, takeover: takeover)
    }

    public func disconnect() async {
        await service.disconnect()
        await base.disconnect()
    }
}
