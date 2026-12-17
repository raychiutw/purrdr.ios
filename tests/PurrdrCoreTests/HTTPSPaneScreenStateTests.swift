import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 主機判讀的畫面項目(`pane.screen_state`,#1409、purrdr.host#347):app 只讀結構化欄位,不讀畫面文字、舊主機不退回讀畫面。
@Suite("HTTPS 主機的畫面判讀")
struct HTTPSPaneScreenStateTests {
    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    private static func start(features: [String]?, reply: String) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: "0.25.0")
        settings.features = features
        settings.usageReplies = ["pane.screen_state": [reply]]
        return try await FakeHostService.start(settings)
    }

    @Test("宣告 pane_screen_state:送 want 列出的項目,回應轉成型別化的值;沒列的項目是 nil")
    func readsState() async throws {
        let reply = #"{"type":"pane.screen_state.result","agent":"claude","live_preview":{"state":"text","text":"Writing the export."},"suggestion":{"state":"none"}}"#
        let service = try await Self.start(features: ["pane_screen_state"], reply: reply)
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).paneScreenState(paneID: "w1:p1", want: [.livePreview, .suggestion])

        #expect(state.agent == "claude")
        #expect(state.livePreview == .text("Writing the export."))
        #expect(state.suggestion == ReportedScreenReading.absent)
        let sent = service.messages(ofType: "pane.screen_state")
        #expect(sent.count == 1)
        #expect(sent.first?["pane_id"] as? String == "w1:p1")
        #expect(sent.first?["want"] as? [String] == ["live_preview", "suggestion"])
    }

    @Test("沒宣告 pane_screen_state:丟需要更新主機服務,不送任何訊息、不退回讀畫面")
    func withoutCapabilityDoesNotFallBack() async throws {
        let service = try await Self.start(features: ["agent_controls"], reply: "{}")
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.self) {
            _ = try await Self.connection(service).paneScreenState(paneID: "w1:p1", want: [.livePreview])
        }

        #expect(service.messages(ofType: "pane.screen_state").isEmpty)
        #expect(service.messages(ofType: "pane.read").isEmpty)
    }

    @Test("unknown、不認得的 state、text 卻沒有文字:都當 unknown;unsupported 照實")
    func unknownStates() async throws {
        let reply = #"{"type":"pane.screen_state.result","live_preview":{"state":"future-state"},"suggestion":{"state":"text"}}"#
        let service = try await Self.start(features: ["pane_screen_state"], reply: reply)
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).paneScreenState(paneID: "w1:p1", want: [.livePreview, .suggestion])

        #expect(state.livePreview == .unknown)
        #expect(state.suggestion == .unknown)
        #expect(UnknownInterpretation.kinds(in: state) == [.livePreview, .suggestion])
        #expect(ReportedScreenReading(.init(state: .unsupported)) == .unsupported)
        #expect(UnknownInterpretation.kinds(in: ReportedScreenState(livePreview: .unsupported, suggestion: .absent)).isEmpty)
    }
}
