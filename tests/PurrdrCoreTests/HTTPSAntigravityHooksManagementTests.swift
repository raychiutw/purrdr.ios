import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// Antigravity 手機核准 hook 的管理(#970、purrdr.host#207):經假主機服務 WebSocket 驗證，回應來自協定範例。
@Suite("HTTPS 主機：Antigravity hook", .timeLimit(.minutes(1)))
struct HTTPSAntigravityHooksManagementTests {
    private static func start(
        _ replies: [String: [String]] = [:], features: [String]? = ["antigravity_approval"], readOnly: Bool = false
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

    @Test("狀態：送 antigravity_hooks.status,讀出有沒有裝")
    func status() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).antigravityHooksState()

        #expect(service.messages(ofType: "antigravity_hooks.status").count == 1)
        #expect(state.antigravityFound)
    }

    @Test("開啟：送 antigravity_hooks.install,回傳安裝後的狀態")
    func install() async throws {
        let reply = #"{"type":"antigravity_hooks.install.result","hooks_active":true,"antigravity_found":true}"#
        let service = try await Self.start(["antigravity_hooks.install": [reply]])
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).installAntigravityHooks()

        #expect(service.messages(ofType: "antigravity_hooks.install").count == 1)
        #expect(state == AntigravityHooksState(isActive: true, antigravityFound: true))
    }

    @Test("關閉：送 antigravity_hooks.remove")
    func remove() async throws {
        let reply = #"{"type":"antigravity_hooks.remove.result","hooks_active":false,"antigravity_found":true}"#
        let service = try await Self.start(["antigravity_hooks.remove": [reply]])
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).removeAntigravityHooks()

        #expect(service.messages(ofType: "antigravity_hooks.remove").count == 1)
        #expect(state == AntigravityHooksState(isActive: false, antigravityFound: true))
    }

    @Test("設定被鎖：帶出 locked_reason")
    func locked() async throws {
        let reply = #"{"type":"antigravity_hooks.status.result","hooks_active":false,"antigravity_found":true,"locked_reason":"hooks.json is read-only"}"#
        let service = try await Self.start(["antigravity_hooks.status": [reply]])
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).antigravityHooksState()

        #expect(state.lockedReason == "hooks.json is read-only")
    }

    @Test("錯誤碼各換成專屬錯誤", arguments: [
        ("antigravity_not_found", AntigravityHooksError.antigravityNotFound),
        ("antigravity_settings_not_json", .antigravitySettingsNotJSON),
        ("host_write_failed", .hostWriteFailed("failed")),
    ])
    func errors(code: String, expected: AntigravityHooksError) async throws {
        let service = try await Self.start(["antigravity_hooks.install": [Self.errorReply(code)]])
        defer { Task { await service.stop() } }

        await #expect(throws: expected) { try await Self.connection(service).installAntigravityHooks() }
    }

    @Test("唯讀裝置：狀態讀得到，開啟與關閉被主機拒絕")
    func readOnlyDevice() async throws {
        let service = try await Self.start(readOnly: true)
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        _ = try await connection.antigravityHooksState()
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.installAntigravityHooks() }
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.removeAntigravityHooks() }
    }

    @Test("主機服務沒有 antigravity_approval 功能：不送出，丟 hostServiceUpdateRequired")
    func missingFeature() async throws {
        let service = try await Self.start(features: ["agent_requests"])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.antigravityApproval, installedVersion: "0.23.0")) {
            try await connection.antigravityHooksState()
        }
        #expect(service.messages(ofType: "antigravity_hooks.status").isEmpty)
    }
}
