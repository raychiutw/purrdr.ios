import Foundation
import PurrdrAgentFeatures
import PurrdrHTTPS

/// 中繼診斷事件(#1211)轉成診斷事件的來源:系統 Console(category `relay`)與可分享的診斷檔。
/// 只有固定代碼與數字;`host` 只用來換成匿名序號(雜湊後存放、Console 標 private),不寫進診斷檔。
public enum RelayConnectionLog {
    /// 一台中繼主機連線的診斷出口。`host` 是只用來換序號的識別字串(連線用配對雜湊、啟用流程用主機 id)。
    public static func context(_ events: DiagnosticEvents, host: String, transport: RelayTransportKind = .relay) -> RelayDiagnosticsContext {
        RelayDiagnosticsContext(sink(events, host: host), transport: transport)
    }

    public static func sink(_ events: DiagnosticEvents, host: String) -> RelayDiagnostics {
        { event in events.record(diagnosticEvent(event, host: host)) }
    }

    public static func diagnosticEvent(_ event: RelayDiagnosticEvent, host: String?) -> DiagnosticEvent {
        .relay(
            host: host, code: event.code, stage: event.stage, reason: event.reason, wire: event.wire, value: event.value,
            fields: event.fields)
    }
}
