import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrSSH
import Testing

/// 啟動 Agent 帶允許清單內的參數(#795、raychiutw/purrdr.host#148):Antigravity 恢復對話走 HTTPS、略過權限的錯誤。
@Suite("HTTPS 啟動 Agent 的參數")
struct HTTPSAgentStartArgumentsTests {
    private static let conversationID = "00000000-0000-4000-8000-000000000000"

    private static func client(to service: FakeHostService) -> HerdrClient {
        HerdrClient(connection: HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" }, appVersion: "9.9.9"))
    }

    private static func sent(_ service: FakeHostService) throws -> [String: Any] {
        let messages = service.log.messages.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        return try #require(messages.last { $0["type"] as? String == "agent.start" })
    }

    private static func start(_ request: NewChatRequest, on service: FakeHostService) async throws {
        try await client(to: service).startAgent(
            name: "ledger", kind: request.agent.canonicalName, paneID: "w1:p1", arguments: request.agentArguments,
            resumeSession: nil, timeout: .seconds(60))
    }

    @Test("Antigravity 恢復對話:--conversation 與對話識別碼各占一個 args 元素")
    func resumesAntigravityConversation() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: "0.19.0"))
        defer { Task { await service.stop() } }

        try await Self.start(NewChatRequest(folder: "/x", agent: .agy, resumeSession: Self.conversationID), on: service)

        let message = try Self.sent(service)
        #expect(message["args"] as? [String] == ["--conversation", Self.conversationID])
        #expect(message["resume_session"] == nil)
    }

    @Test("Antigravity 接續最近一次:args 是 -c")
    func continuesLastAntigravityConversation() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: "0.19.0"))
        defer { Task { await service.stop() } }

        try await Self.start(NewChatRequest(folder: "/x", agent: .agy, continuesLastSession: true), on: service)

        #expect(try Self.sent(service)["args"] as? [String] == ["-c"])
    }

    @Test("Claude:權限模式仍走 permission_mode,其餘參數放 args")
    func claudeKeepsPermissionModeField() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: "0.19.0"))
        defer { Task { await service.stop() } }

        try await Self.client(to: service).startAgent(
            name: "ledger", kind: "claude", paneID: "w1:p1", arguments: ["--permission-mode", "plan", "--model", "opus"], timeout: .seconds(60))

        let message = try Self.sent(service)
        #expect(message["permission_mode"] as? String == "plan")
        #expect(message["args"] as? [String] == ["--model", "opus"])
    }

    @Test("Codex 的 --no-daemon 仍由主機服務自己加:不重複送")
    func codexNoDaemonIsNotSentAsArgument() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: "0.19.0"))
        defer { Task { await service.stop() } }

        try await Self.start(NewChatRequest(folder: "/x", agent: .codex), on: service)

        #expect(try Self.sent(service)["args"] == nil)
    }

    @Test("主機服務 0.18.2 不收 args:不送出,回「需要更新主機服務」")
    func olderHostServiceRequiresUpdate() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: "0.18.2"))
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.hostServiceUpdateRequired(.agentStartArguments, installedVersion: "0.18.2")) {
            try await Self.start(NewChatRequest(folder: "/x", agent: .agy, continuesLastSession: true), on: service)
        }
        #expect(!service.log.messages.contains { $0.contains("agent.start") })
    }

    @Test("主機說對話不存在:錯誤是對話紀錄缺席,畫面說明恢復不了")
    func missingConversationIsExplained() async throws {
        let service = try await FakeHostService.start(.init(hostServiceVersion: "0.19.0", agentStartErrorCode: "transcript_absent"))
        defer { Task { await service.stop() } }

        await #expect(throws: TranscriptReadError.absent) {
            try await Self.start(NewChatRequest(folder: "/x", agent: .agy, resumeSession: Self.conversationID), on: service)
        }
    }

    @Test("主機拒絕參數與主機關閉略過權限:各有專屬錯誤,不是看不懂的回應")
    func hostRefusalsHaveOwnErrors() async throws {
        let refused = try await FakeHostService.start(.init(hostServiceVersion: "0.19.0", agentStartErrorCode: "agent_argument_not_allowed"))
        defer { Task { await refused.stop() } }
        await #expect(throws: HostServiceError.agentArgumentNotAllowed) {
            try await Self.start(NewChatRequest(folder: "/x", agent: .agy, continuesLastSession: true), on: refused)
        }

        let disabled = try await FakeHostService.start(.init(hostServiceVersion: "0.19.0", agentStartErrorCode: "bypass_permissions_disabled"))
        defer { Task { await disabled.stop() } }
        await #expect(throws: HostServiceError.bypassPermissionsDisabled) {
            try await Self.start(NewChatRequest(folder: "/x", agent: .claude, permissionMode: .bypassPermissions), on: disabled)
        }
    }

    @Test("主機回 device_pending_approval:專屬錯誤,不是泛用 herdr 錯誤")
    func pendingApprovalHasDedicatedError() async throws {
        let pending = try await FakeHostService.start(.init(hostServiceVersion: "0.19.0", agentStartErrorCode: "device_pending_approval"))
        defer { Task { await pending.stop() } }
        await #expect(throws: HostServiceError.devicePendingApproval) {
            try await Self.start(NewChatRequest(folder: "/x", agent: .claude), on: pending)
        }
    }
}

/// 開始前的確認(#795):略過權限與自動模式的文字分開,每次都問。
@Suite("新聊天的權限確認")
struct NewChatPermissionConfirmationTests {
    @Test("略過權限:Agent 不會再詢問;自動模式:由 Claude 判斷;其餘不需要確認")
    func confirmationKinds() {
        #expect(ClaudePermissionMode.bypassPermissions.confirmation == .neverAsks)
        #expect(ClaudePermissionMode.auto.confirmation == .classifierDecides)
        for mode in [ClaudePermissionMode.agentDefault, .manual, .acceptEdits, .plan] {
            #expect(mode.confirmation == nil, "\(mode)")
        }
    }
}
