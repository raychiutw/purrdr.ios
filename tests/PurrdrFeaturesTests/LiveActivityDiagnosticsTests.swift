import Foundation
@testable import PurrdrAgentFeatures
import Testing

/// 即時動態開啟結果的診斷(#988):診斷檔只有固定代碼、錯誤種類與 `areActivitiesEnabled`,不含內容。
@Suite("即時動態診斷")
struct LiveActivityDiagnosticsTests {
    @Test("診斷檔:類別 liveactivity、代碼、原因與 enabled 值")
    func recordHasOnlyCodes() {
        let at = Date(timeIntervalSince1970: 0)
        let record = DiagnosticEvents.record(
            for: .liveActivity(code: "request_failed", reason: "ActivityKit.ActivityAuthorizationError.3", value: 1), at: at,
            ordinals: HostOrdinals())
        #expect(record == DiagnosticEventRecord(
            at: at, category: "liveactivity", code: "request_failed", reason: "ActivityKit.ActivityAuthorizationError.3", value: 1))
    }

    @Test("Console 固定文字不含動態內容")
    func consoleText() {
        let event = DiagnosticEvent.liveActivity(code: "request_skipped", reason: "disabled", value: 0)
        #expect(event.consoleFixedText == "live activity request_skipped: disabled (enabled=0)")
        #expect(event.consoleDetail == nil)
    }
}
