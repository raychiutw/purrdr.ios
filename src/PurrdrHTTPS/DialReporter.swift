import Foundation
import PurrdrCore

/// 一次撥號(與它連上後的 session)的唯一通報點(#1499、spec #1494)。
///
/// 撥號的每個事實(開始、連上、失敗、結束)只在這裡通報一次,同時產生三份下游:
/// 備援的 `DialEvent`、HTTPS 連線診斷(`HTTPSConnectionEvent`,Console 與診斷檔)、操作記錄的 `relay` 事件。
/// 三份由同一個呼叫衍生,所以不會出現備援以為撥號失敗、診斷記錄卻寫連上的漂移。
///
/// `DialEvent` 表達不了的細節(毫秒數、撥號序號、結束原因代碼、被取代的退避秒數、`welcome_timeout` 的連續次數)
/// 由呼叫端以參數帶進來,記在同一筆診斷上;`welcome_timeout`、`welcome_ok`、`request_timeout`、`session_rebuilt`
/// 是撥號之內的階段或 session 層事件,不是「這組連不連得上」,仍留在原處。
struct DialReporter: Sendable {
    let dial: Int
    let events: DialEventSink
    let diagnostics: HTTPSConnectionDiagnostics?
    /// 操作記錄的出口(任何傳輸有給就有)。
    let relay: RelayDiagnosticsContext?
    let lastEndCode: LastEndCode

    /// HTTPS 與 SSH 橋接的撥號各階段由共用層記;中繼的由中繼傳輸自己記。
    private var shared: RelayDiagnosticsContext? { relay.flatMap { $0.transport == .relay ? nil : $0 } }

    func started() {
        shared?.emit(RelayDiagnosticEvent("dial_started", fields: ["dial": dial]))
    }

    func connected(attempt: DialEventSink.Attempt?, elapsed: Duration) {
        attempt?.finish(.connected)
        diagnostics?(.connected(dial: dial))
        if let shared {
            shared.emit(RelayDiagnosticEvent(
                "connected", value: elapsed.milliseconds, fields: ["dial": dial, "live": shared.wireConnected()]))
        }
    }

    func failed(_ error: any Error, attempt: DialEventSink.Attempt?, elapsed: Duration) {
        // 被取消的撥號(disconnect、retire)不是這組連不上:診斷照記,不送 DialEvent。
        let cancelled = error is CancellationError || Task.isCancelled
        attempt?.finish(cancelled ? nil : .dialFailed(DialFailure.classify(error)))
        diagnostics?(.dialFailed(dial: dial, error: HTTPSConnectionEvent.kind(of: error), elapsed: elapsed))
        shared?.emit(RelayDiagnosticEvent(
            "dial_failed", reason: RelayDiagnosticsContext.reason(of: error), value: elapsed.milliseconds, fields: ["dial": dial]))
    }

    /// 連上過的 session 結束。`replacedBackoff` 是被別的連線取代(4000)時算出的退避。
    func ended(reason: HTTPSDropReason, lifetime: Duration, replacedBackoff: Duration?) {
        // app 自己關閉(disconnect、retire)不算掉線。
        if reason != .disconnectRequested { events.send(.dropped) }
        if let replacedBackoff {
            relay?.emit(RelayDiagnosticEvent("replaced_backoff", value: replacedBackoff.milliseconds))
        }
        diagnostics?(.dropped(dial: dial, reason: reason, lifetime: lifetime))
        if let shared {
            shared.emit(RelayDiagnosticEvent(
                "closed", reason: reason.relayDiagnosticCode, value: lifetime.milliseconds,
                fields: ["dial": dial, "live": shared.wireClosed()]))
        }
        if let relay {
            lastEndCode.set(reason.relayDiagnosticCode)
            relay.emit(RelayDiagnosticEvent(
                "session_ended", reason: reason.relayDiagnosticCode, value: lifetime.milliseconds, fields: ["dial": dial]))
        }
    }
}
