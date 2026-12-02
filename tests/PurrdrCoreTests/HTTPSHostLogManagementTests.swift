import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 事件日誌與 Claude Code hook 的管理(#784):經假主機服務 WebSocket 驗證，回應來自協定範例。
@Suite("HTTPS 主機：事件日誌與 Claude Code hook")
struct HTTPSHostLogManagementTests {
    private static let retentionDays90 = #"{"type":"journal.set_retention.result","journal":{"retention":"days_90","used_bytes":1048576,"capacity_bytes":2147483648}}"#
    private static let retentionOff = #"{"type":"journal.set_retention.result","journal":{"retention":"off","used_bytes":0,"capacity_bytes":2147483648}}"#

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

    @Test("日誌狀態：送 journal.status,讀出期限、用量與容量上限")
    func status() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).journalState()

        #expect(service.messages(ofType: "journal.status").count == 1)
        #expect(state == JournalState(retention: .days30, usedBytes: 1_048_576, capacityBytes: 2_147_483_648))
    }

    @Test("不認得的期限：retention 是 nil,用量照讀")
    func unknownRetention() async throws {
        let reply = #"{"type":"journal.status.result","journal":{"retention":"days_365","used_bytes":5,"capacity_bytes":10}}"#
        let service = try await Self.start(["journal.status": [reply]])
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).journalState()

        #expect(state == JournalState(retention: nil, usedBytes: 5, capacityBytes: 10))
    }

    @Test("改期限：送 journal.set_retention 帶對應的期限值，回傳改完後的狀態", arguments: [
        (JournalRetention.days7, "days_7"), (.days30, "days_30"), (.days90, "days_90"), (.forever, "forever"), (.off, "off"),
    ])
    func setRetention(retention: JournalRetention, wire: String) async throws {
        let service = try await Self.start(["journal.set_retention": [Self.retentionDays90]])
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).setJournalRetention(retention)

        #expect(service.messages(ofType: "journal.set_retention").first?["retention"] as? String == wire)
        #expect(state.retention == .days90)
    }

    @Test("關閉日誌：回傳的狀態期限是 off、用量 0")
    func turnOff() async throws {
        let service = try await Self.start(["journal.set_retention": [Self.retentionOff]])
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).setJournalRetention(.off)

        #expect(state == JournalState(retention: .off, usedBytes: 0, capacityBytes: 2_147_483_648))
    }

    @Test("清除：送 journal.clear,回傳清除後的用量")
    func clear() async throws {
        let service = try await Self.start()
        defer { Task { await service.stop() } }

        let state = try await Self.connection(service).clearJournal()

        #expect(service.messages(ofType: "journal.clear").count == 1)
        #expect(state.usedBytes == 32)
    }

    @Test("日誌已關閉時清除：journal_disabled 換成 journalDisabled")
    func clearWhenDisabled() async throws {
        let service = try await Self.start(["journal.clear": [Self.errorReply("journal_disabled")]])
        defer { Task { await service.stop() } }

        await #expect(throws: HostLogError.journalDisabled) { try await Self.connection(service).clearJournal() }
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
        ("claude_not_found", HostLogError.claudeNotFound),
        ("claude_settings_not_json", .claudeSettingsNotJSON),
        ("host_write_failed", .hostWriteFailed("failed")),
    ])
    func hookErrors(code: String, expected: HostLogError) async throws {
        let service = try await Self.start(["claude_hooks.remove": [Self.errorReply(code)]])
        defer { Task { await service.stop() } }

        await #expect(throws: expected) { try await Self.connection(service).removeClaudeHooks() }
    }

    @Test("唯讀裝置：狀態讀得到，改期限、清除與關閉 hook 被主機拒絕")
    func readOnlyDevice() async throws {
        let service = try await Self.start(readOnly: true)
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        _ = try await connection.journalState()
        _ = try await connection.claudeHooksState()
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.setJournalRetention(.off) }
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.clearJournal() }
        await #expect(throws: HostServiceError.readOnlyDevice) { try await connection.removeClaudeHooks() }
    }

    @Test("主機服務太舊：不送出，丟 hostServiceUpdateRequired")
    func oldHostService() async throws {
        let service = try await Self.start(version: "0.18.0")
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.eventJournal, installedVersion: "0.18.0")) {
            try await connection.journalState()
        }
        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.claudeHooks, installedVersion: "0.18.0")) {
            try await connection.claudeHooksState()
        }
        #expect(service.messages(ofType: "journal.status").isEmpty)
        #expect(service.messages(ofType: "claude_hooks.status").isEmpty)
    }
}
