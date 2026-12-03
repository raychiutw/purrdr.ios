import Foundation
import PurrdrCore
import PurrdrSSH

// 錄製的 `herdr terminal session control` 串流回放(只給測試用,#783):app 的 Pane 終端機一律經主機服務,
// 不再在 SSH 上執行這個指令;這裡保留的是「錄下來的真實 frame 與關閉原因能被正確判讀」的守門。

/// 只實作 Pane 終端機的連線:在主機通道上執行 `terminalSessionControl` 並以 `PaneTerminalConnection(session:)` 讀它。
struct ExecPaneTerminalConnection: ForwardingHostConnection {
    let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
    let channel: any HostChannel
    let herdr: HerdrInstallation

    func openPaneTerminal(target: String, columns: Int, rows: Int, takeover: Bool) async throws -> PaneTerminalConnection {
        let command = HerdrCommand.terminalSessionControl(target: target, columns: columns, rows: rows, takeover: takeover, herdr: herdr)
        return PaneTerminalConnection(session: try await channel.execute(command))
    }
}

extension PaneTerminalClient {
    /// 測試用:Pane 終端機經主機通道的 exec session(回放錄製的串流)。
    public init(channel: any HostChannel, herdr: HerdrInstallation = HerdrInstallation()) {
        self.init(connection: ExecPaneTerminalConnection(channel: channel, herdr: herdr))
    }
}
