import CryptoKit
import Foundation
import Synchronization
import os
import PurrdrNotificationContent

// 診斷事件(#688、spec #679):型別化的連線事件,只有兩個出口——
// 系統 Console(固定文字公開、主機位址與動態內容私密)與可分享的診斷檔(只有類別、代碼、主機匿名序號)。
// 事件可能從 NIO event loop 的回呼鏈上送來:`record` 只做擷取與排程,組字串、查序號、寫檔都在內部背景序列佇列(AGENTS.md #470)。

/// 連線為什麼結束(診斷代碼,與 SSH 的 `SSHDropReason` 一一對應;核心以外的模組不依賴 SSH)。
public enum DiagnosticDropReason: String, Sendable, Equatable {
    case keepaliveTimeout = "keepalive_timeout"
    case channelOpenTimeout = "channel_open_timeout"
    case disconnectRequested = "disconnect_requested"
    case networkError = "network_error"
    case closedByPeer = "closed_by_peer"
    /// HTTPS(#689):心跳逾時、權杖被拒。
    case heartbeatTimeout = "heartbeat_timeout"
    case tokenRejected = "token_rejected"

    var consoleText: String {
        switch self {
        case .keepaliveTimeout: "keepalive timeout"
        case .channelOpenTimeout: "channel open timeout"
        case .disconnectRequested: "disconnect requested by the app"
        case .networkError: "network error"
        case .closedByPeer: "closed by the host or the network"
        case .heartbeatTimeout: "heartbeat timeout"
        case .tokenRejected: "device token rejected"
        }
    }
}

/// 連線事件屬於哪種連線方式(Console category 與診斷檔的 category)。
public enum DiagnosticTransport: String, Sendable, Equatable {
    case ssh
    case https
}

/// 即時動態開啟結果的診斷代碼(固定代碼,寫進診斷檔;#988)。沒有紀錄表示 app 沒要求開。
public enum LiveActivityDiagnosticCode: String, Sendable, Equatable {
    /// app 要開,系統成功開了。
    case requestOK = "request_ok"
    /// app 要開,`Activity.request` 丟錯(`reason` 是錯誤 domain.code)。
    case requestFailed = "request_failed"
    /// app 要開,但系統設定不允許(沒有呼叫 `Activity.request`)。
    case requestSkippedDisabled = "request_skipped_disabled"
}

/// 一個診斷事件。`host` 是主機位址(只給 Console 用、標 private;診斷檔只寫匿名序號),`detail` 是動態描述(只給 Console、標 private)。
public enum DiagnosticEvent: Sendable, Equatable {
    case connected(host: String, dial: Int, transport: DiagnosticTransport = .ssh)
    /// `error` 只能是錯誤種類名稱(不含關聯值)。
    case dialFailed(host: String, dial: Int, error: String, detail: String, transport: DiagnosticTransport = .ssh)
    case dropped(host: String, dial: Int, reason: DiagnosticDropReason, lifetimeSeconds: Int, detail: String?, transport: DiagnosticTransport = .ssh)
    case networkChanged(droppedConnections: Int, detail: String)
    /// 回前景時連線沿用還是重撥。
    case foregroundDecision(backgroundSeconds: Int, redial: Bool)
    /// 會員流程結果碼(`code` 是固定代碼,`detail` 是後台回傳的動態內容)。
    case member(code: String, detail: String?)
    /// 作答「需要你」的結果(#713):`code` 與 `reason` 都是固定代碼,不含題目、選項或文字。
    case answer(code: String, reason: String?)
    /// 讀對話紀錄失敗、聊天顯示「無法更新對話」:`error` 只是錯誤種類(`類別.代碼`,不含關聯值、路徑或內容)。
    case conversationRead(error: String)
    /// 測試通知失敗(#815):`reason` 是固定代碼(通道錯誤附型別與種類),`value` 是 exit code、HTTP 狀態碼或耗時秒數;`detail` 只給 Console。
    case pushTest(reason: String, value: Int?, detail: String?)
    /// 即時動態開啟結果(#988):`reason` 只有 `requestFailed` 帶,是錯誤的 domain.code。
    case liveActivity(code: LiveActivityDiagnosticCode, reason: String?)
    /// Pane 終端機重播沒有成功(#902):`code` 是固定代碼(`replay_timeout`、`replay_failed`),不含內容。
    case terminalReplay(code: String)
    /// 中繼模式的事件(#1211):`code`、`stage`、`reason` 都是固定代碼,`wire` 是連線序號,`value` 是毫秒或次數,`fields` 是其他數字。
    /// `host` 只用來換成匿名序號(位址雜湊;Console 標 private),不寫進診斷檔。
    /// 三種傳輸共用層的事件也走這裡,`fields["transport"]` 是傳輸代碼:1 = HTTPS、2 = SSH(經主機服務橋接)、3 = 中繼(`RelayTransportKind`)。
    case relay(host: String?, code: String, stage: String?, reason: String?, wire: Int?, value: Int?, fields: [String: Int])
    /// 主機的判讀 app 看不懂(`unknown`):`kind` 是判讀類別代碼,`agent` 是 Agent 種類;不含內容。
    case interpretationUnknown(kind: String, agent: String)
    /// 一次「送出進主機」(#1540):`source` 是來源代碼(`SendSource`),`keyPrefix` 是冪等識別碼前 8 碼,
    /// `length` 是文字長度,`hash` 是文字的短雜湊(8 碼);不含原文。
    case sendAttempt(source: String, keyPrefix: String, length: Int, hash: String)

    /// Console 的 category(Console.app 以 subsystem `com.raychiu.purrdr` 篩選)。
    public var consoleCategory: String {
        switch self {
        case .connected(_, _, let transport), .dialFailed(_, _, _, _, let transport), .dropped(_, _, _, _, _, let transport): transport.rawValue
        case .networkChanged, .foregroundDecision: "hosts"
        case .member: "member"
        case .answer: "answer"
        case .conversationRead: "conversation"
        case .pushTest: "push"
        case .liveActivity: "liveactivity"
        case .terminalReplay: "terminal"
        case .relay: "relay"
        case .interpretationUnknown: "interpretation"
        case .sendAttempt: "send"
        }
    }

    public var host: String? {
        switch self {
        case .connected(let host, _, _), .dialFailed(let host, _, _, _, _), .dropped(let host, _, _, _, _, _): host
        case .relay(let host, _, _, _, _, _, _): host
        case .networkChanged, .foregroundDecision, .member, .answer, .conversationRead, .pushTest, .liveActivity, .terminalReplay, .interpretationUnknown, .sendAttempt: nil
        }
    }

    /// 固定文字(不含動態內容),Console 以 public 記錄。
    public var consoleFixedText: String {
        switch self {
        case .connected(_, let dial, _): "dial \(dial) connected"
        case .dialFailed(_, let dial, let error, _, _): "dial \(dial) failed: \(error)"
        case .dropped(_, let dial, let reason, let lifetime, _, _): "dial \(dial) dropped after \(lifetime)s: \(reason.consoleText)"
        case .networkChanged(let count, _): "Network path changed: dropping \(count) host connection(s)"
        case .foregroundDecision(let seconds, let redial): "foreground after \(seconds)s: \(redial ? "redial" : "reuse")"
        case .member(let code, _): code
        case .answer(let code, let reason): reason.map { "answer \(code): \($0)" } ?? "answer \(code)"
        case .conversationRead(let error): "read failed: \(error)"
        case .pushTest(let reason, let value, _): value.map { "test notification failed: \(reason) (\($0))" } ?? "test notification failed: \(reason)"
        case .liveActivity(let code, let reason): "live activity \(code.rawValue)" + (reason.map { ": \($0)" } ?? "")
        case .terminalReplay(let code): "terminal \(code)"
        case .interpretationUnknown(let kind, let agent): "unknown interpretation \(kind) agent=\(agent)"
        case .sendAttempt(let source, let keyPrefix, let length, let hash): "send \(source) key=\(keyPrefix) length=\(length) hash=\(hash)"
        case .relay(_, let code, let stage, let reason, let wire, let value, let fields):
            ["relay \(code)"]
                .appending(stage.map { "stage=\($0)" }).appending(reason.map { "reason=\($0)" })
                .appending(wire.map { "wire=\($0)" }).appending(value.map { "value=\($0)" })
                .appending(contentsOf: fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
                .joined(separator: " ")
        }
    }

    /// 動態內容(Console 以 private 記錄)。
    public var consoleDetail: String? {
        switch self {
        case .connected, .foregroundDecision, .answer, .conversationRead, .liveActivity, .terminalReplay, .relay, .interpretationUnknown, .sendAttempt: nil
        case .dialFailed(_, _, _, let detail, _): detail
        case .dropped(_, _, _, _, let detail, _): detail
        case .networkChanged(_, let detail): detail
        case .member(_, let detail): detail
        case .pushTest(_, _, let detail): detail
        }
    }

    /// 固定文字加動態內容(測試與人讀用)。
    public var consoleText: String {
        guard let detail = consoleDetail, !detail.isEmpty else { return consoleFixedText }
        if case .dialFailed = self { return consoleFixedText }
        return "\(consoleFixedText): \(detail)"
    }
}

/// 診斷檔裡的一筆事件:沒有主機位址與動態描述,只有類別、代碼、原因代碼、主機匿名序號與數值。
public struct DiagnosticEventRecord: Equatable, Sendable {
    public var at: Date
    public var category: String
    public var code: String
    public var reason: String?
    /// 主機在這份檔案裡的匿名序號(「主機 2」的 2)。
    public var host: Int?
    public var dial: Int?
    /// 中繼事件的階段代碼(固定代碼)與其他數字(連線存活數、嘗試次數、HTTP 狀態碼…)。
    public var stage: String?
    public var fields: [String: Int]
    /// 事件的數值:中斷時是連線壽命秒數、網路切換是丟棄的連線數、回前景是背景秒數。
    public var value: Int?

    public init(
        at: Date, category: String, code: String, reason: String? = nil, host: Int? = nil, dial: Int? = nil, value: Int? = nil,
        stage: String? = nil, fields: [String: Int] = [:]
    ) {
        self.stage = stage
        self.fields = fields
        self.at = at
        self.category = category
        self.code = code
        self.reason = reason
        self.host = host
        self.dial = dial
        self.value = value
    }
}

/// 主機位址 → 匿名序號(從 1 起,同一份檔案內固定)。位址只以雜湊存放。
public final class HostOrdinals: Sendable {
    private let state: Mutex<[String: Int]>
    private let persist: @Sendable ([String: Int]) -> Void

    public init(initial: [String: Int] = [:], persist: @escaping @Sendable ([String: Int]) -> Void = { _ in }) {
        state = Mutex(initial)
        self.persist = persist
    }

    public func ordinal(for host: String) -> Int {
        let key = DiagnosticHash.reason(host)
        let (value, changed, snapshot) = state.withLock { map -> (Int, Bool, [String: Int]) in
            if let existing = map[key] { return (existing, false, map) }
            let next = (map.values.max() ?? 0) + 1
            map[key] = next
            return (next, true, map)
        }
        if changed { persist(snapshot) }
        return value
    }

    /// 存在 `UserDefaults` 的對應表(只有位址雜湊與序號)。
    public static func userDefaults(_ defaults: UserDefaults, key: String = "diagnostics.hostOrdinals") -> HostOrdinals {
        nonisolated(unsafe) let defaults = defaults
        return HostOrdinals(initial: defaults.dictionary(forKey: key) as? [String: Int] ?? [:]) { map in defaults.set(map, forKey: key) }
    }
}

/// 診斷用的穩定雜湊(SHA-256 前 8 bytes 的十六進位,16 字元)。
public enum DiagnosticHash {
    /// 閃退原因等不能留原文的字串。
    public static func reason(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// 診斷事件的入口。任何執行緒都能呼叫 `record`;Console 一律記,診斷檔只在「操作記錄」開著時寫。
public final class DiagnosticEvents: Sendable {
    private let sink: (any DiagnosticLogStoring)?
    private let isEnabled: @Sendable () -> Bool
    private let console: @Sendable (DiagnosticEvent) -> Void
    private let ordinals: HostOrdinals
    private let clock: @Sendable () -> Date
    private let queue = DispatchQueue(label: "purrdr.diagnostic-events", qos: .utility)

    public init(
        sink: (any DiagnosticLogStoring)?, isEnabled: @escaping @Sendable () -> Bool,
        console: @escaping @Sendable (DiagnosticEvent) -> Void = DiagnosticEvents.systemConsole,
        ordinals: HostOrdinals = HostOrdinals(), clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.sink = sink
        self.isEnabled = isEnabled
        self.console = console
        self.ordinals = ordinals
        self.clock = clock
    }

    /// 不記錄的實作(測試、UI 測試)。
    public static let discarding = DiagnosticEvents(sink: nil, isEnabled: { false }, console: { _ in })

    public func record(_ event: DiagnosticEvent) {
        let at = clock()
        queue.async { [self] in
            console(event)
            guard isEnabled(), let sink else { return }
            sink.append([.event(Self.record(for: event, at: at, ordinals: ordinals))])
        }
    }

    /// 等排進佇列的事件都處理完(測試與離開前用)。
    public func flush() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { continuation.resume() }
        }
    }

    static func record(for event: DiagnosticEvent, at: Date, ordinals: HostOrdinals) -> DiagnosticEventRecord {
        let category = event.consoleCategory
        let host = event.host.map(ordinals.ordinal(for:))
        switch event {
        case .connected(_, let dial, _):
            return DiagnosticEventRecord(at: at, category: category, code: "connected", host: host, dial: dial)
        case .dialFailed(_, let dial, let error, _, _):
            return DiagnosticEventRecord(at: at, category: category, code: "dial_failed", reason: error, host: host, dial: dial)
        case .dropped(_, let dial, let reason, let lifetime, _, _):
            return DiagnosticEventRecord(at: at, category: category, code: "dropped", reason: reason.rawValue, host: host, dial: dial, value: lifetime)
        case .networkChanged(let count, _):
            return DiagnosticEventRecord(at: at, category: category, code: "network_changed", value: count)
        case .foregroundDecision(let seconds, let redial):
            return DiagnosticEventRecord(at: at, category: category, code: "foreground", reason: redial ? "redial" : "reuse", value: seconds)
        case .member(let code, _):
            return DiagnosticEventRecord(at: at, category: category, code: code)
        case .answer(let code, let reason):
            return DiagnosticEventRecord(at: at, category: category, code: code, reason: reason)
        case .conversationRead(let error):
            return DiagnosticEventRecord(at: at, category: category, code: "read_failed", reason: error)
        case .pushTest(let reason, let value, _):
            return DiagnosticEventRecord(at: at, category: category, code: "push_test_failed", reason: reason, value: value)
        case .liveActivity(let code, let reason):
            return DiagnosticEventRecord(at: at, category: category, code: code.rawValue, reason: reason)
        case .terminalReplay(let code):
            return DiagnosticEventRecord(at: at, category: category, code: code)
        case .interpretationUnknown(let kind, let agent):
            return DiagnosticEventRecord(at: at, category: category, code: "interpretation_unknown", reason: "\(kind):\(agent)")
        case .sendAttempt(let source, let keyPrefix, let length, let hash):
            return DiagnosticEventRecord(at: at, category: category, code: "send_attempt", reason: "\(source) \(keyPrefix) \(hash)", value: length)
        case .relay(_, let code, let stage, let reason, let wire, let value, let fields):
            return DiagnosticEventRecord(
                at: at, category: category, code: code, reason: reason, host: host, dial: wire, value: value, stage: stage, fields: fields)
        }
    }

    /// 系統 Console(`os.Logger`):固定文字 public,主機位址與動態內容 private。
    public static let systemConsole: @Sendable (DiagnosticEvent) -> Void = { event in
        let logger = Logger(subsystem: AppIdentity.current.logSubsystem, category: event.consoleCategory)
        let text = event.consoleFixedText
        let detail = event.consoleDetail ?? ""
        switch event {
        case .connected, .foregroundDecision, .member(_, nil), .relay:
            if let host = event.host {
                logger.notice("\(host, privacy: .private): \(text, privacy: .public)")
            } else {
                logger.notice("\(text, privacy: .public)")
            }
        default:
            if let host = event.host {
                logger.error("\(host, privacy: .private): \(text, privacy: .public) \(detail, privacy: .private)")
            } else {
                logger.error("\(text, privacy: .public) \(detail, privacy: .private)")
            }
        }
    }
}

private extension Array where Element == String {
    func appending(_ element: String?) -> [String] { element.map { self + [$0] } ?? self }
    func appending(contentsOf elements: [String]) -> [String] { self + elements }
}
