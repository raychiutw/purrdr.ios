import Foundation

/// 開 Pane 終端機的 client:經主機連線接上 pane(主機服務的 `pane.terminal.*`,SSH 主機經橋接,ADR-0005、#783)。
///
/// 協定的實測行為見 `docs/research/terminal-session-control-macos.md`。wire format(NDJSON、snake_case)
/// 只在這個檔案處理。
public struct PaneTerminalClient: Sendable {
    private let connection: any HostConnection

    public init(connection: any HostConnection) {
        self.connection = connection
    }

    /// 以 controller 身分接上 `target`(pane id 或 terminal id),以 `columns`×`rows` 做 handshake。
    public func control(target: String, columns: Int, rows: Int, takeover: Bool = false, userOpened: Bool = false) async throws -> PaneTerminalConnection {
        try await connection.openPaneTerminal(target: target, columns: columns, rows: rows, takeover: takeover, userOpened: userOpened)
    }

    /// 向主機讀這個 Pane 最近輸出的純文字(`pane.read` 的 `recent_unwrapped`,自動折行併回一行):「選取文字」在主機不認得重播時的文字來源(#896),也是拷貝併行的依據(#1745)。
    public func readScreenText(paneID: String, lines: Int) async throws -> String {
        try await connection.readPaneScreen(paneID: paneID, lines: lines, format: .unwrappedText)
    }

    /// 這個 Pane 上現在的 Agent(讀一次最新快照)。
    public func currentAgent(paneID: String) async throws -> Agent? {
        try await connection.readSnapshot().agents.first { $0.paneID == paneID }
    }

    /// 主機有沒有宣告某項能力(三態:`nil` 是不知道,畫面不據此提示)。
    public func hostAdvertises(_ feature: HostServiceFeature) async -> Bool? {
        await connection.hostAdvertises(feature)
    }

    /// 向主機問這個 Pane 畫面上的判讀項目(`pane.screen_state`);判讀在主機,app 不讀畫面文字(ADR-0037)。
    public func screenState(paneID: String, want: [ScreenStateItem]) async throws -> ReportedScreenState {
        try await connection.paneScreenState(paneID: paneID, want: want)
    }
}

/// Pane 終端機連線底下的傳輸:主機服務的串流(SSH 主機經橋接)。
package protocol PaneTerminalTransport: Sendable {
    /// 送一則輸入(不含 `.release`)。
    func send(_ input: TerminalInput) async throws
    /// 放開 controller 並結束這條連線。
    func release() async
    /// 這條連線的主機認不認得重播(`terminal_replay`,#902);不認得時 `replay()` 一律回 `nil`。
    var supportsReplay: Bool { get }
    /// 向主機要這個 Pane 的終端機歷史與目前畫面(主機服務的 `pane.terminal.replay`)。
    func replay() async throws -> TerminalReplay?
}

extension PaneTerminalTransport {
    package func replay() async throws -> TerminalReplay? { nil }
}

/// 主機重播的 Pane 終端機內容(#902):餵進格數為 `columns`×`rows` 的新 terminal,就還原歷史、畫面與游標。
public struct TerminalReplay: Sendable, Equatable {
    public var columns: Int
    public var rows: Int
    /// 全部分塊依序串起來的 ANSI bytes(分塊可能切在跳脫序列中間,不能單獨解析)。
    public var bytes: Data

    public init(columns: Int, rows: Int, bytes: Data) {
        self.columns = columns
        self.rows = rows
        self.bytes = bytes
    }
}

/// 一條 Pane 終端機連線。`events` 結束時連線就結束了;要再接上得開新連線。
public actor PaneTerminalConnection {
    /// 主機送來的事件，依到達順序。最後一個一定是 `.closed`、`.disconnected` 或 `.failed`。
    public nonisolated let events: AsyncStream<PaneTerminalEvent>
    /// 唯讀裝置(HTTPS 以 observe 接上):只能看，輸入會被主機拒絕。
    public nonisolated let isViewOnly: Bool
    /// 主機認得重播(#902):畫面可以改用本機 scrollback,重連時消費重播。
    public nonisolated var supportsReplay: Bool { transport.supportsReplay }

    private let transport: any PaneTerminalTransport

    /// 事件由傳輸自己產生(主機服務已轉好的畫面更新;SSH 與 HTTPS 一樣,#783)。
    package init(events: AsyncStream<PaneTerminalEvent>, transport: any PaneTerminalTransport, isViewOnly: Bool) {
        self.events = events
        self.transport = transport
        self.isViewOnly = isViewOnly
    }

    /// 送一則輸入。
    public func send(_ input: TerminalInput) async throws {
        guard input != .release else { return await release() }
        try await transport.send(input)
    }

    /// 送出鍵盤輸入的 bytes。超過單則上限時切成多則(herdr 收到 > 1 MiB 的單則輸入會直接斷線，不送 closed)。
    public func send(bytes: Data) async throws {
        for chunk in TerminalInput.chunks(of: bytes) {
            try await send(chunk)
        }
    }

    /// 要這個 Pane 的歷史與目前畫面;主機不認得重播時回 `nil`。
    public func replay() async throws -> TerminalReplay? {
        try await transport.replay()
    }

    /// 放開 controller 並關閉連線。主機會恢復桌機的 pane 尺寸。
    public func release() async {
        await transport.release()
    }
}

/// Pane 終端機連線上的事件。
public enum PaneTerminalEvent: Sendable, Equatable {
    /// 一次畫面更新。
    case frame(TerminalFrame)
    /// herdr 結束了這條連線，並說明原因。
    case closed(TerminalCloseReason)
    /// 沒有收到 `terminal.closed` 就斷了:可以重新連線。不要看 exit code(一律是 0)。
    case disconnected
    /// herdr 沒有跑起來(例如主機上找不到 herdr);`reason` 是主機的分類,`message` 是 stderr(只給開發者,畫面不顯示)。
    case failed(TerminalFailureReason, exitCode: Int32, message: String)
}

/// 一個 `terminal.frame`:可以直接餵給終端機模擬器的 ANSI bytes。
public struct TerminalFrame: Sendable, Equatable {
    /// 每條連線從 1 起算。
    public var seq: UInt64
    public var columns: Int
    public var rows: Int
    /// `true` 是完整重繪(第一個 frame、resize 後、擁有權變動時),`false` 是增量差異。
    public var full: Bool
    public var bytes: Data

    public init(seq: UInt64, columns: Int, rows: Int, full: Bool, bytes: Data) {
        self.seq = seq
        self.columns = columns
        self.rows = rows
        self.full = full
        self.bytes = bytes
    }
}

/// Pane 終端機「結束」(`ending` 是 closed)的原因。由主機服務的 `pane.terminal.closed.code` 對應而來
/// (purrdr.host#350、spec #1401);app 不比對 herdr 的原文。
public enum TerminalCloseReason: Sendable, Equatable {
    /// 我方 release 或關閉 stdin。
    case detached
    /// 別的 client 以 `--takeover` 接管了。
    case takenOver
    /// 已經有別的 client 在操作這個 pane,要「接管」才能接上。
    case alreadyAttached
    /// 主機上沒有這個 pane。
    case notFound
    /// pane 裡的程式結束了。herdr 不提供 exit code。
    case exited
    /// 主機認不得原因(或這個版本的 app 不認得新的碼)。
    case unknown

    /// 主機的結構化原因碼對應。`herdr_not_installed` 只會出現在 failed,closed 收到就是主機不該送的值,當 unknown。
    /// 沒帶碼的情況(舊版主機)不在這裡:一律經 `PaneTerminalEvent.closing(code:hostAdvertisesCodes:releaseRequested:)`。
    public init(code: HostServiceProtocol.PaneTerminalCloseCode) {
        switch code {
        case .detached: self = .detached
        case .takenOver: self = .takenOver
        case .alreadyAttached: self = .alreadyAttached
        case .notFound: self = .notFound
        case .exited: self = .exited
        case .herdrNotInstalled, .unknown, .unrecognized: self = .unknown
        }
    }
}

extension PaneTerminalEvent {
    /// 主機說 Pane 終端機「關閉」(`ending` 是 closed)時的事件,全 app 只有這一處判斷。
    /// - 有碼:以碼為準(不比對 reason 的文字)。
    /// - 沒碼、我方已送過 release:`.detached`(關閉是我方造成的)。
    /// - 沒碼、沒送過 release:主機沒宣告 `pane_terminal_close_codes`(舊版)是一般連線中斷(`.disconnected`,可以重新連線);
    ///   有宣告或不知道是主機該給卻沒給,原因不明(`.unknown`)。
    /// 「請更新主機服務」只留給主機缺能力的**失敗**(`TerminalFailureReason.hostUpdateRequired`)。
    public static func closing(
        code: HostServiceProtocol.PaneTerminalCloseCode?, hostAdvertisesCodes: Bool?, releaseRequested: Bool
    ) -> PaneTerminalEvent {
        if let code { return .closed(TerminalCloseReason(code: code)) }
        if releaseRequested { return .closed(.detached) }
        return hostAdvertisesCodes == false ? .disconnected : .closed(.unknown)
    }
}

/// Pane 終端機「沒跑起來」(`ending` 是 failed)的原因,與 `TerminalCloseReason` 分開,各自只有可能出現的情況。
public enum TerminalFailureReason: Sendable, Equatable {
    /// 主機上找不到 herdr。
    case herdrNotInstalled
    /// 主機認不得(其他沒跑起來的原因)。
    case unknown
    /// 主機服務沒宣告 `pane_terminal_close_codes`(舊版):請使用者更新主機服務。
    case hostUpdateRequired

    public init(code: HostServiceProtocol.PaneTerminalCloseCode?, hostAdvertisesCodes: Bool?) {
        switch code {
        case .herdrNotInstalled: self = .herdrNotInstalled
        case .detached, .takenOver, .alreadyAttached, .notFound, .exited, .unknown, .unrecognized: self = .unknown
        case nil: self = hostAdvertisesCodes == false ? .hostUpdateRequired : .unknown
        }
    }
}

/// 送進 control stdin 的一則訊息。
public enum TerminalInput: Sendable, Equatable {
    /// 鍵盤輸入的原始 bytes。
    case bytes(Data)
    /// 改變 viewport 格數。主機的 pane PTY 會跟著改，並回一個 full frame。
    case resize(columns: Int, rows: Int)
    /// 捲動。主機依 pane 狀態決定捲主機端 scrollback、送滾輪事件或方向鍵;
    /// 程式自己處理滾輪時 `lines` 會被忽略，所以每滑過一列送一則 `lines: 1`。
    case scroll(ScrollDirection, lines: Int = 1, column: Int, row: Int, source: ScrollSource = .wheel)
    /// 放開 controller。
    case release

    public enum ScrollDirection: String, Sendable {
        case up
        case down
    }

    /// 捲動的來源(herdr 依此與 Pane 狀態決定怎麼處理)。
    public enum ScrollSource: String, Sendable {
        /// 滾輪或單指滑動。
        case wheel
        /// 實體鍵盤 Page Up／Down:一般 shell 捲主機 scrollback `lines` 列，否則送 `ESC[5~`／`ESC[6~` 給程式。
        case pageKey = "page_key"
    }

    /// 單則輸入的上限。herdr 的硬上限是 1 MiB(超過直接斷線);這裡留很大的餘裕。
    public static let maxChunk = 64 * 1024

    /// 把輸入切成每則不超過 `maxChunk` 的 `.bytes`。
    public static func chunks(of data: Data) -> [TerminalInput] {
        stride(from: 0, to: data.count, by: maxChunk).map { offset in
            let start = data.startIndex + offset
            return .bytes(Data(data[start..<min(start + maxChunk, data.endIndex)]))
        }
    }
}
