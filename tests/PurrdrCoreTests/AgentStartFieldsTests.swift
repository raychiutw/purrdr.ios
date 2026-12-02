import Foundation
import PurrdrCore
import PurrdrSSH
import Testing

@testable import PurrdrHTTPS

/// `agent.start` 的欄位對應與錯誤碼對應(#795):不經網路的純邏輯。
@Suite("agent.start 欄位與錯誤對應")
struct AgentStartFieldsTests {
    private static let conversationID = "00000000-0000-4000-8000-000000000000"

    private static func fields(_ request: NewChatRequest) throws -> (mode: HostServiceProtocol.ClaudePermissionMode?, args: [String]) {
        try HerdrMethod.startFields(kind: request.agent.canonicalName, arguments: request.agentArguments, method: "agent.start")
    }

    @Test("Antigravity 恢復:--conversation 與識別碼各占一個 args 元素,不帶 permission_mode")
    func antigravityResume() throws {
        let fields = try Self.fields(NewChatRequest(folder: "/x", agent: .agy, resumeSession: Self.conversationID))
        #expect(fields.args == ["--conversation", Self.conversationID])
        #expect(fields.mode == nil)
    }

    @Test("Antigravity 接續最近一次:-c")
    func antigravityContinue() throws {
        #expect(try Self.fields(NewChatRequest(folder: "/x", agent: .agy, continuesLastSession: true)).args == ["-c"])
    }

    @Test("Claude:權限模式走 permission_mode,其餘放 args")
    func claudeModeAndOthers() throws {
        let fields = try HerdrMethod.startFields(
            kind: "claude", arguments: ["--permission-mode", "plan", "--model", "opus"], method: "agent.start")
        #expect(fields.mode == .plan)
        #expect(fields.args == ["--model", "opus"])
    }

    @Test("不認得的權限模式:不送出")
    func unknownModeIsUnsupported() {
        #expect(throws: HostServiceError.unsupported("agent.start")) {
            try HerdrMethod.startFields(kind: "claude", arguments: ["--permission-mode", "yolo"], method: "agent.start")
        }
    }

    @Test("Codex 的 --no-daemon 由主機服務自己加:不放進 args;多帶的同名參數照送")
    func codexNoDaemon() throws {
        #expect(try Self.fields(NewChatRequest(folder: "/x", agent: .codex)).args.isEmpty)
        let doubled = try HerdrMethod.startFields(kind: "codex", arguments: ["--no-daemon", "--no-daemon"], method: "agent.start")
        #expect(doubled.args == ["--no-daemon"])
    }

    @Test("啟動參數的功能門檻是主機服務 0.19.0")
    func featureThreshold() {
        #expect(!HostServiceFeature.agentStartArguments.isAvailable(onHostServiceVersion: "0.18.2"))
        #expect(!HostServiceFeature.agentStartArguments.isAvailable(onHostServiceVersion: nil))
        #expect(HostServiceFeature.agentStartArguments.isAvailable(onHostServiceVersion: "0.19.0"))
    }

    @Test("主機的錯誤碼:參數不允許、關閉略過權限、對話不存在各有專屬錯誤")
    func errorMapping() {
        func mapped(_ code: HostServiceProtocol.ErrorCode) -> any Error {
            HTTPSHostConnection.error(for: HostServiceProtocol.ErrorMessage(code: code, message: "m"))
        }
        #expect(mapped(.agentArgumentNotAllowed) as? HostServiceError == .agentArgumentNotAllowed)
        #expect(mapped(.bypassPermissionsDisabled) as? HostServiceError == .bypassPermissionsDisabled)
        #expect(mapped(.transcriptAbsent) as? TranscriptReadError == .absent)
    }
}
