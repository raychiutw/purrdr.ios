import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// Claude Code hook 的管理(#784):經假主機服務 WebSocket 驗證，回應來自協定範例。
@Suite("HTTPS 主機：Claude Code hook", .timeLimit(.minutes(1)))
struct HTTPSClaudeHooksManagementTests {
    private static func start(
        _ replies: [String: [String]] = [:], version: String = "0.19.0", readOnly: Bool = false
    ) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: version)
        settings.usageReplies = replies
        if readOnly { settings.readOnlyTokens = ["token-ok"] }
        return try await FakeHostService.start(settings)
    }

    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    private static func errorReply(_ code: String, _ message: String = "failed") -> String {
        #"{"type":"error","code":"\#(code)","message":"\#(message)"}"#
    }

    @Test("hook 狀態：送 claude_hooks.status,讀出有沒有裝")
    func hooksStatus() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).claudeHooksState()

        #expect(service.messages(ofType: "claude_hooks.status").count == 1)
        #expect(state == ClaudeHooksState(isActive: true, claudeFound: true))
    }

    @Test("單獨關閉 hook：送 claude_hooks.remove,回傳還原後的狀態")
    func removeHooks() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).removeClaudeHooks()

        #expect(service.messages(ofType: "claude_hooks.remove").count == 1)
        #expect(state == ClaudeHooksState(isActive: false, claudeFound: true))
    }

    @Test("設定被鎖：帶出 locked_reason")
    func hooksLocked() async throws {
        let reply = #"{"type":"claude_hooks.status.result","hooks_active":false,"claude_found":true,"locked_reason":"disableAllHooks is set"}"#
        let service = try await Self.start(["claude_hooks.status": [reply]])
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).claudeHooksState()

        #expect(state.lockedReason == "disableAllHooks is set")
    }

    @Test("hook 的錯誤碼各換成專屬錯誤", arguments: [
        ("claude_not_found", ClaudeHooksError.claudeNotFound),
        ("claude_settings_not_json", .claudeSettingsNotJSON),
        ("host_write_failed", .hostWriteFailed("failed")),
    ])
    func hookErrors(code: String, expected: ClaudeHooksError) async throws {
        let service = try await Self.start(["claude_hooks.remove": [Self.errorReply(code)]])
        defer { Task { await service.stop() } }

        await #expect(throws: expected) { try await Self.connection(service).removeClaudeHooks() }
    }

    @Test("唯讀裝置：狀態讀得到，關閉 hook 被主機拒絕")
    func readOnlyDevice() async throws {
        let service = try await Self.start(readOnly: true)
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        _ = try await connection.claudeHooksState()
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.removeClaudeHooks() }
    }

    @Test("主機服務太舊：不送出，丟 hostServiceUpdateRequired")
    func oldHostService() async throws {
        let service = try await Self.start(version: "0.18.0")
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.claudeHooks, installedVersion: "0.18.0")) {
            try await connection.claudeHooksState()
        }
        #expect(service.messages(ofType: "claude_hooks.status").isEmpty)
    }

    @Test("開啟 hook:送 claude_hooks.install,回傳安裝後的狀態")
    func installHooks() async throws {
        let reply = #"{"type":"claude_hooks.install.result","hooks_active":true,"claude_found":true}"#
        let service = try await Self.start(["claude_hooks.install": [reply]])
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).installClaudeHooks()

        #expect(service.messages(ofType: "claude_hooks.install").count == 1)
        #expect(state == ClaudeHooksState(isActive: true, claudeFound: true))
    }

    @Test("唯讀裝置:開啟 hook 被主機拒絕")
    func installReadOnly() async throws {
        let service = try await Self.start(readOnly: true)
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.readOnlyDevice) { try await Self.connection(service).installClaudeHooks() }
    }

    /// 撥號永遠不返回、也不理取消(模擬 SSH 橋接卡住,#989)。
    private struct StuckTransport: HostServiceTransport {
        func open(bearerToken: String) async throws -> any WebSocketSession {
            await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
            throw HostServiceError.unreachable
        }
    }

    @Test("撥號卡住:讀 hook 狀態在期限到丟逾時,不永遠等(#989)")
    func statusDeadlineWhenDialHangs() async throws {
        let sleeper = RecordingSleeper(fires: { _ in true })
        let connection = HTTPSHostConnection(transport: StuckTransport(), deviceToken: { "token-ok" }, sleep: sleeper.sleep)

        await #expect(throws: HostCommandError.deadlineExceeded) { try await connection.claudeHooksState() }
    }
}
