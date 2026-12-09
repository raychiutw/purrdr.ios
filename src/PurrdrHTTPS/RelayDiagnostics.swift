import Foundation
import PurrdrCore
import Synchronization

// 中繼模式的診斷事件(#1211):連線、握手、接回、憑證、啟用、撤銷各階段的固定代碼與數字。
// 只記固定代碼、數字與列舉原因:不記主機名稱、位址、權杖、憑證、金鑰雜湊、訊息內容或錯誤原文。
// 事件可能在 NIO event loop 的回呼鏈或任何 actor 上送出,接收端(`DiagnosticEvents.record`)只做擷取與排程、不阻塞;
// 這裡也不做任何會改變連線行為的事(只在既有流程呼叫 `emit`)。

/// 一筆中繼診斷事件。`wire` 是連線序號(每次撥號遞增),`value` 是主要的數字(毫秒或次數),其餘數字放 `fields`。
public struct RelayDiagnosticEvent: Sendable, Equatable {
    public var code: String
    /// 固定的原因代碼(`RelayDiagnosticsContext.reason(of:)` 的結果或列舉常數)。
    public var reason: String?
    public var wire: Int?
    public var value: Int?
    public var fields: [String: Int]
    /// 事件發生在哪個階段(固定代碼,例如 `ticket`、`host_wait`、`hello`、`noise`、`resume`)。
    public var stage: String?

    public init(
        _ code: String, reason: String? = nil, stage: String? = nil, wire: Int? = nil, value: Int? = nil, fields: [String: Int] = [:]
    ) {
        self.code = code
        self.stage = stage
        self.reason = reason
        self.wire = wire
        self.value = value
        self.fields = fields
    }
}

/// 接收中繼診斷事件。可能從任何執行緒呼叫,實作不可阻塞。
public typealias RelayDiagnostics = @Sendable (RelayDiagnosticEvent) -> Void

/// 診斷事件的傳輸代碼(事件 `fields["transport"]` 的值,固定):1 = HTTPS(Tailscale)、2 = SSH(經主機服務橋接)、3 = 中繼。
public enum RelayTransportKind: Int, Sendable {
    case https = 1
    case ssh = 2
    case relay = 3
}

/// 一台中繼主機連線共用的診斷狀態:連線序號、同時存活的連線數與計時。
public final class RelayDiagnosticsContext: Sendable {
    private struct State {
        var wires = 0
        var live = 0
        var tickets = 0
    }

    private let sink: RelayDiagnostics
    private let state = Mutex(State())
    private let clock: @Sendable () -> ContinuousClock.Instant
    public let transport: RelayTransportKind

    public init(
        _ sink: @escaping RelayDiagnostics, transport: RelayTransportKind = .relay,
        clock: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.sink = sink
        self.transport = transport
        self.clock = clock
    }

    /// 每筆事件都帶固定欄位 `transport`(三種傳輸的共用層事件靠它區分)。
    public func emit(_ event: RelayDiagnosticEvent) {
        var event = event
        if event.fields["transport"] == nil { event.fields["transport"] = transport.rawValue }
        sink(event)
    }

    public var now: ContinuousClock.Instant { clock() }

    /// 下一個連線序號(撥號開始時)。
    func nextWire() -> Int { state.withLock { $0.wires += 1; return $0.wires } }
    /// 協商完成、連線算存活:回目前存活數。
    func wireConnected() -> Int { state.withLock { $0.live += 1; return $0.live } }
    /// 存活的連線結束:回目前存活數。
    func wireClosed() -> Int { state.withLock { $0.live = max(0, $0.live - 1); return $0.live } }
    /// 領第幾張憑證(行程內遞增:連線每次撥號都重領,看得出重領頻率)。
    func nextTicket() -> Int { state.withLock { $0.tickets += 1; return $0.tickets } }
    /// 目前存活的連線數。
    public var live: Int { state.withLock { $0.live } }

    public func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let parts = (clock() - start).components
        return Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
    }

    /// 錯誤的固定原因代碼:只有列舉案例名或型別名稱,不含關聯值與錯誤原文。
    public static func reason(of error: any Error) -> String {
        if error is CancellationError { return "cancelled" }
        if let error = error as? HostCommandError, error == .deadlineExceeded { return "deadline" }
        if let error = error as? HerdrError, case .deadlineExceeded = error { return "deadline" }
        if error is RelayConnectionError { return "relay." + caseName(error) }
        if error is RelayHandshakeError { return "handshake." + caseName(error) }
        if error is RelayEndpointError { return "endpoint." + caseName(error) }
        if error is RelayEnrollmentError { return "enrollment." + caseName(error) }
        if error is HostServiceError { return "service." + caseName(error) }
        if error is BackendError { return "backend." + caseName(error) }
        if let error = error as? URLError { return "URLError.\(error.code.rawValue)" }
        return "other"
    }

    private static func caseName(_ value: Any) -> String {
        String(String(describing: value).prefix { $0 != "(" })
    }

    /// 後台錯誤的 HTTP 狀態碼(只有 `BackendError.backend` 有)。
    public static func status(of error: any Error) -> Int? {
        if case BackendError.backend(let status, _, _)? = error as? BackendError { return status }
        return nil
    }

    /// 後台錯誤碼 → 固定代碼(只收已知的中繼錯誤碼,其他一律 `other`,不把後台文字寫進記錄)。
    public static func backendCode(of error: any Error) -> String? {
        guard case BackendError.backend(_, let code, _)? = error as? BackendError else { return nil }
        let known: Set<String> = ["relay_not_enabled", "relay_quota_exhausted", "relay_device_limit", "relay_pairing_invalid", "invalid_access_token", "invalid_refresh_token"]
        return known.contains(code) ? code : "other"
    }
}

/// 中繼服務控制通知的固定代碼。
extension RelayControlNotice {
    var diagnosticCode: String {
        switch self {
        case .peerUp: "peer_up"
        case .peerDown: "peer_down"
        case .dropped: "dropped"
        case .unknown: "unknown"
        }
    }
}

/// 一條連線的一次撥號過程:序號、開始時間與目前階段(逾時、失敗時說明卡在哪一步)。
final class RelayWireTrace: Sendable {
    let context: RelayDiagnosticsContext
    let wire: Int
    let start: ContinuousClock.Instant
    private let currentStage = Mutex("ticket")

    init(context: RelayDiagnosticsContext) {
        self.context = context
        wire = context.nextWire()
        start = context.now
    }

    var stage: String { currentStage.withLock { $0 } }
    func enter(_ stage: String) { currentStage.withLock { $0 = stage } }
    var elapsedMilliseconds: Int { context.milliseconds(since: start) }

    func emit(_ code: String, reason: String? = nil, stage: String? = nil, value: Int? = nil, fields: [String: Int] = [:]) {
        context.emit(RelayDiagnosticEvent(code, reason: reason, stage: stage, wire: wire, value: value, fields: fields))
    }
}

extension HTTPSDropReason {
    /// 連線結束原因的固定代碼(不含 `networkError` 的錯誤描述)。
    var relayDiagnosticCode: String {
        switch self {
        case .heartbeatTimeout: "heartbeat_timeout"
        case .tokenRejected: "token_rejected"
        case .disconnectRequested: "disconnect_requested"
        case .networkError: "network_error"
        case .closedByPeer: "closed_by_peer"
        }
    }
}

/// 上一條 session 結束原因的固定代碼(重建 session 時記進 `session_rebuilt`)。
final class LastEndCode: Sendable {
    private let stored = Mutex<String?>(nil)
    var value: String? { stored.withLock { $0 } }
    func set(_ code: String) { stored.withLock { $0 = code } }
}
