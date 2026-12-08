import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// Codex 標題設定的管理(#1014、purrdr.host#229):經假主機服務 WebSocket 驗證，回應來自協定範例。
@Suite("HTTPS 主機：Codex 標題設定", .timeLimit(.minutes(1)))
struct HTTPSCodexPaneTitleManagementTests {
    private static func start(
        _ replies: [String: [String]] = [:], features: [String]? = ["codex_pane_title"], readOnly: Bool = false
    ) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: "0.23.0")
        settings.usageReplies = replies
        settings.features = features
        if readOnly { settings.readOnlyTokens = ["token-ok"] }
        return try await FakeHostService.start(settings)
    }

    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    private static func errorReply(_ code: String, _ message: String = "failed") -> String {
        #"{"type":"error","code":"\#(code)","message":"\#(message)"}"#
    }

    private static func setting(_ state: String, byPurrdr: Bool = false) -> String {
        #"{"state":"\#(state)","installed_by_purrdr":\#(byPurrdr),"path":".codex/config.toml"}"#
    }

    @Test("狀態：送 codex_pane_title.status,讀出狀態與路徑")
    func status() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }

        let setting = try await Self.connection(service).codexPaneTitleSetting()

        #expect(service.messages(ofType: "codex_pane_title.status").count == 1)
        #expect(setting == CodexPaneTitleSetting(state: .notEnabled, installedByPurrdr: false, path: ".codex/config.toml"))
    }

    @Test("四種狀態各自對應", arguments: [
        ("enabled", CodexPaneTitleSetting.State.enabled), ("not_enabled", .notEnabled),
        ("codex_not_found", .codexNotFound), ("config_unreadable", .configUnreadable),
    ])
    func states(raw: String, expected: CodexPaneTitleSetting.State) async throws {
        let reply = #"{"type":"codex_pane_title.status.result","setting":\#(Self.setting(raw))}"#
        let service = try await Self.start(["codex_pane_title.status": [reply]])
        defer { Task { await service.stop() } }

        #expect(try await Self.connection(service).codexPaneTitleSetting().state == expected)
    }

    @Test("未知的 state(較新主機):當成無法判斷,不是 enabled")
    func unknownState() async throws {
        let reply = #"{"type":"codex_pane_title.status.result","setting":\#(Self.setting("something_new"))}"#
        let service = try await Self.start(["codex_pane_title.status": [reply]])
        defer { Task { await service.stop() } }

        #expect(try await Self.connection(service).codexPaneTitleSetting().state == .unknown)
    }

    @Test("開啟：送 codex_pane_title.install,帶出新狀態與要重開")
    func install() async throws {
        let reply = #"{"type":"codex_pane_title.install.result","setting":\#(Self.setting("enabled", byPurrdr: true)),"restart_required":true}"#
        let service = try await Self.start(["codex_pane_title.install": [reply]])
        defer { Task { await service.stop() } }

        let outcome = try await Self.connection(service).installCodexPaneTitle()

        #expect(service.messages(ofType: "codex_pane_title.install").count == 1)
        #expect(outcome.setting.state == .enabled)
        #expect(outcome.setting.installedByPurrdr)
        #expect(outcome.restartRequired)
    }

    @Test("還原：送 codex_pane_title.restore,帶出結果與沒動的原因")
    func restore() async throws {
        let restored = #"{"type":"codex_pane_title.restore.result","restored":true,"setting":\#(Self.setting("not_enabled"))}"#
        let skipped = #"{"type":"codex_pane_title.restore.result","restored":false,"reason":"user_configured","setting":\#(Self.setting("enabled"))}"#
        let service = try await Self.start(["codex_pane_title.restore": [restored, skipped]])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        let first = try await connection.restoreCodexPaneTitle()
        let second = try await connection.restoreCodexPaneTitle()

        #expect(first.restored && first.skipped == nil && first.setting.state == .notEnabled)
        #expect(!second.restored && second.skipped == .userConfigured && second.setting.state == .enabled)
    }

    @Test("錯誤碼各換成專屬錯誤", arguments: [
        ("codex_pane_title_config_not_found", CodexPaneTitleError.configNotFound),
        ("codex_pane_title_config_unsafe", .configUnsafe),
        ("codex_pane_title_permission_denied", .permissionDenied),
        ("codex_pane_title_failed", .failed("failed")),
        ("host_write_failed", .hostWriteFailed("failed")),
    ])
    func errors(code: String, expected: CodexPaneTitleError) async throws {
        let service = try await Self.start(["codex_pane_title.install": [Self.errorReply(code)]])
        defer { Task { await service.stop() } }

        await #expect(throws: expected) { try await Self.connection(service).installCodexPaneTitle() }
    }

    @Test("唯讀裝置：狀態讀得到，開啟與還原被主機拒絕")
    func readOnlyDevice() async throws {
        let service = try await Self.start(readOnly: true)
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        _ = try await connection.codexPaneTitleSetting()
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.installCodexPaneTitle() }
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.restoreCodexPaneTitle() }
    }

    @Test("主機服務沒有 codex_pane_title 功能：不送出，丟 hostServiceUpdateRequired")
    func missingFeature() async throws {
        let service = try await Self.start(features: ["agent_requests"])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.codexPaneTitle, installedVersion: "0.23.0")) {
            try await connection.codexPaneTitleSetting()
        }
        #expect(service.messages(ofType: "codex_pane_title.status").isEmpty)
    }
}
