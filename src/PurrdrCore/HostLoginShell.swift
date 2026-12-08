import Foundation

/// 主機服務持有的登入 Shell(purrdr.host#208、ADR-0010):app 只開、接上、放開、送按鍵與關閉,
/// 不能指定要執行的程式。離開畫面或斷線只是放開(Shell 繼續在主機上跑),回來接上時主機重播離開期間的輸出。
public protocol LoginShellHosting: Sendable {
    /// 主機服務認得登入 Shell(`welcome.features` 有 `login_shell`)。
    func supportsLoginShell() async throws -> Bool
    /// 開一個新的登入 Shell,這條連線就是它的 attach 者(沒有重播)。唯讀裝置丟 `HostServiceError.readOnlyDevice`。
    func openLoginShell(columns: Int, rows: Int) async throws -> LoginShellConnection
    /// 接上開著的登入 Shell:事件的第一則是重播(歷史與目前畫面),之後是新輸出。
    /// 已結束或不是這支裝置開的丟 `LoginShellError.notFound`。
    func attachLoginShell(id: String, columns: Int, rows: Int) async throws -> LoginShellConnection
    /// 這支裝置開的、還在跑的登入 Shell(`shell.list`;別的裝置開的看不到)。app 重開後靠它找回沒關的 shell。
    func listLoginShells() async throws -> [LoginShellSummary]
    /// 不接上就關閉指定的 shell(`shell.close`):找不到丟 `LoginShellError.notFound`。
    func closeLoginShell(id: String) async throws
}

/// 主機上一個還在跑的登入 Shell 的摘要(`shell.list`)。
public struct LoginShellSummary: Sendable, Equatable, Identifiable {
    public var id: String
    /// RFC 3339(UTC)。
    public var openedAt: String
    /// 目前有沒有連線 attach(可能是這支裝置自己別的連線)。
    public var attached: Bool

    public init(id: String, openedAt: String, attached: Bool) {
        self.id = id
        self.openedAt = openedAt
        self.attached = attached
    }
}

public enum LoginShellError: Error, Equatable, Sendable {
    /// 這個 shell 已經結束,或不是這支裝置開的。
    case notFound
    /// 每支裝置最多同時 3 個。
    case limitReached
}

/// 登入 Shell 傳輸的輸入模式(`shell.input_modes`)。
public struct LoginShellInputModes: Sendable, Equatable {
    public var applicationCursor: Bool
    public var applicationKeypad: Bool
    public var kittyKeyboardFlags: Int
    public var bracketedPaste: Bool
    public var altScreen: Bool

    public init(
        applicationCursor: Bool = false, applicationKeypad: Bool = false, kittyKeyboardFlags: Int = 0,
        bracketedPaste: Bool = false, altScreen: Bool = false
    ) {
        self.applicationCursor = applicationCursor
        self.applicationKeypad = applicationKeypad
        self.kittyKeyboardFlags = kittyKeyboardFlags
        self.bracketedPaste = bracketedPaste
        self.altScreen = altScreen
    }
}

/// 登入 Shell 連線上的事件,依到達順序。
public enum LoginShellEvent: Sendable, Equatable {
    /// attach 時的歷史與目前畫面(餵進格數為 `columns`×`rows` 的新 terminal)。
    case replay(TerminalReplay)
    /// PTY 的輸出(ANSI bytes)。
    case output(Data)
    case inputModes(LoginShellInputModes)
    /// 主機放開了這條連線(`too_slow`);Shell 仍在跑,重新 attach 即可。
    case detached(reason: String)
    /// Shell 結束了(`exited`、`closed`、`idle`、`device_revoked`、`shutdown`)。
    case closed(reason: String, exitCode: Int?)
    /// 連線斷了,Shell 仍在主機上(可以再 attach)。
    case disconnected
}

/// 登入 Shell 連線底下的傳輸(主機服務)。
package protocol LoginShellTransport: Sendable {
    func send(bytes: Data) async throws
    func resize(columns: Int, rows: Int) async throws
    func detach() async
    func close() async throws
}

/// 一條登入 Shell 連線。`events` 結束時就不再有訊息;最後一則是 `.closed` 或 `.disconnected`(或呼叫端 detach)。
public actor LoginShellConnection {
    public nonisolated let id: String
    public nonisolated let events: AsyncStream<LoginShellEvent>
    private let transport: any LoginShellTransport

    package init(id: String, events: AsyncStream<LoginShellEvent>, transport: any LoginShellTransport) {
        self.id = id
        self.events = events
        self.transport = transport
    }

    /// 送出鍵盤輸入的 bytes;超過單則上限時切成多則。
    public func send(bytes: Data) async throws {
        for chunk in TerminalInput.chunks(of: bytes) {
            guard case .bytes(let data) = chunk else { continue }
            try await transport.send(bytes: data)
        }
    }

    public func resize(columns: Int, rows: Int) async throws {
        try await transport.resize(columns: columns, rows: rows)
    }

    /// 放開(Shell 繼續在主機上跑)。
    public func detach() async {
        await transport.detach()
    }

    /// 手動關閉:主機終止 Shell。
    public func close() async throws {
        try await transport.close()
    }
}
