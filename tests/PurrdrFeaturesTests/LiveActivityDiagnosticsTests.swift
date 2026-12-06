import Foundation
@testable import PurrdrAgentFeatures
import Testing

/// 即時動態開啟結果的診斷(#988):診斷檔只有固定代碼與錯誤 domain.code,不含內容。
@Suite("即時動態診斷")
struct LiveActivityDiagnosticsTests {
    @Test("診斷檔:類別 liveactivity、固定代碼、原因")
    func recordHasOnlyCodes() {
        let at = Date(timeIntervalSince1970: 0)
        let failed = DiagnosticEvents.record(
            for: .liveActivity(code: .requestFailed, reason: "com.apple.ActivityKit.ActivityAuthorizationError.3"), at: at, ordinals: HostOrdinals())
        #expect(failed == DiagnosticEventRecord(
            at: at, category: "liveactivity", code: "request_failed", reason: "com.apple.ActivityKit.ActivityAuthorizationError.3"))
        let skipped = DiagnosticEvents.record(for: .liveActivity(code: .requestSkippedDisabled, reason: nil), at: at, ordinals: HostOrdinals())
        #expect(skipped == DiagnosticEventRecord(at: at, category: "liveactivity", code: "request_skipped_disabled"))
    }

    @Test("Console 固定文字不含動態內容")
    func consoleText() {
        let event = DiagnosticEvent.liveActivity(code: .requestSkippedDisabled, reason: nil)
        #expect(event.consoleFixedText == "live activity request_skipped_disabled")
        #expect(event.consoleDetail == nil)
    }
}
