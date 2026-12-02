import Foundation
import PurrdrCore

/// 測試通知失敗 → 診斷事件(#815)。
public enum PushTestFailureDiagnostic {
    public static func event(for error: any Error, elapsed: Duration) -> DiagnosticEvent {
        let diagnosis = PushTestFailureDiagnosis(error: error, elapsed: elapsed)
        return .pushTest(reason: diagnosis.reason, value: diagnosis.value, detail: diagnosis.detail)
    }
}
