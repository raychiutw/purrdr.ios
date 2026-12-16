import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// Antigravity 聊天的唯讀資訊(#446):從畫面狀態列讀「模式 · 模型 · effort」,標題顯示非 default 的模式、輸入列顯示模型膠囊(只顯示、不能在 app 切換)。
/// 對話紀錄是 agy 1.5.14 的真實錄製(`live-1.5.14/transcript.jsonl`),畫面是真實錄製的 `agy-idle-*`。**不對任何真實 agent 送按鍵。**
@MainActor
@Suite("對話閱讀：Antigravity 狀態列")
struct ConversationAntigravityStatusTests {
    static let bridge = HerdrCommand.bridge()
    static let paneID = ConversationModelTests.paneID
    static let conversationID = "00000000-0000-4000-8000-000000000000"

    static func opened(links: ConversationModel.HostLinks = .init()) async throws -> ConversationModelTests.Setup {
        let setup = try ConversationModelTests.setup(transcript: nil, knownSessionID: conversationID, links: links)
        try setup.shell.write(
            Fixtures.otherAgentTranscript("antigravity/live-1.5.14/transcript.jsonl"),
            to: ".gemini/antigravity-cli/brain/\(conversationID)/.system_generated/logs/transcript.jsonl")
        await setup.host.bridge.expect(bridge, reply: OtherAgentConversationTests.snapshot(kind: "agy", session: ["kind": "id", "value": conversationID]))
        await setup.model.poll()
        return setup
    }

    static func opened(controls: ReportedAgentControls, links: ConversationModel.HostLinks = .init()) async throws -> (setup: ConversationModelTests.Setup, reader: FakeAgentControlsReader) {
        let reader = FakeAgentControlsReader(controls)
        var links = links
        links.agentControlsReader = reader
        let setup = try await opened(links: links)
        await setup.model.refreshControls()
        return (setup, reader)
    }

    @Test("主機回報 plan 模式:顯示模型膠囊,但不能切換模型;不讀畫面")
    func planModeShownFromHost() async throws {
        let (setup, _) = try await Self.opened(controls: .antigravity(mode: "plan"))

        #expect(setup.model.permissionMode == .plan)
        #expect(setup.model.showsModelCapsule)
        #expect(setup.model.supportsPermissionMode)
        #expect(setup.model.canSwitchPermissionMode)
        #expect(!setup.model.canChooseModel)
        #expect(setup.model.modelChoiceLock == .notVerified(documentedFor: "Antigravity CLI 1.5.14"))
        #expect(await setup.host.bridge.executions.filter { $0.stdinText.contains(#""method":"pane.read""#) }.isEmpty)
    }

    @Test("主機回報 normal(default 模式)是一般模式")
    func defaultMode() async throws {
        let (setup, _) = try await Self.opened(controls: .antigravity(mode: "normal"))

        #expect(setup.model.permissionMode == .normal)
    }

    @Test("主機回報的模型與 effort:顯示名稱與摘要")
    func modelAndEffortFromHost() async throws {
        let (setup, _) = try await Self.opened(controls: .antigravity(model: "Gemini 4 Neon", effort: "medium"))

        #expect(setup.model.modelName == "Gemini 4 Neon")
        #expect(setup.model.modelSummary == "Gemini 4 Neon · \(String(localized: "Medium"))")
    }

    @Test("主機讀不出模式(unknown):沒有目前模式,不猜")
    func unknownModeIsNil() async throws {
        let (setup, _) = try await Self.opened(controls: .antigravity(mode: nil))

        #expect(setup.model.permissionMode == nil)
        #expect(!setup.model.canSwitchPermissionMode)
    }

    @Test("讀取失敗沿用上次的值")
    func failureKeepsLast() async throws {
        let (setup, reader) = try await Self.opened(controls: .antigravity(mode: "acceptEdits"))
        #expect(setup.model.permissionMode == .acceptEdits)

        await reader.set(.failure)
        await setup.model.refreshControls()

        #expect(setup.model.permissionMode == .acceptEdits)
    }

    @Test("主機沒宣告 agent_controls:不退回讀畫面,顯示需要更新主機服務")
    func hostWithoutCapabilityShowsUpdateHint() async throws {
        let reader = FakeAgentControlsReader(.updateRequired)
        let setup = try await Self.opened(links: .init(agentControlsReader: reader))
        await setup.model.refreshControls()

        #expect(setup.model.controlsNeedHostUpdate)
        #expect(setup.model.permissionMode == nil)
        #expect(setup.model.modelName == nil)
        #expect(await setup.host.bridge.executions.filter { $0.stdinText.contains(#""method":"pane.read""#) }.isEmpty)
    }

    // MARK: - statusline 包裝(#448):裝了優先用

    /// 把真實錄製的 statusline 輸入包成包裝腳本存的 session 檔,再解析成狀態。
    static func status(_ name: String, contextPercent: Double? = nil) throws -> ClaudeSessionStatus {
        var input = try #require(try JSONSerialization.jsonObject(with: Fixtures.otherAgentTranscript("antigravity/live-1.5.14/\(name).json")) as? [String: Any])
        if let contextPercent { input["context_window"] = ["used_percentage": contextPercent, "context_window_size": 1_048_576] }
        let file = try JSONSerialization.data(withJSONObject: [
            "captured_at": Date().timeIntervalSince1970, "session_id": conversationID, "status_line_input": input,
        ] as [String: Any])
        return try #require(ClaudeSessionStatus(sessionFile: file))
    }

    static func opened(statusFile name: String, contextPercent: Double? = nil) async throws -> ConversationModelTests.Setup {
        let reader = ConversationSessionStatusTests.Reader([conversationID: try status(name, contextPercent: contextPercent)])
        let setup = try await opened(links: .init(agentSessionStatusReaders: [.agy: reader]))
        await setup.model.refreshSessionStatusIfDue()
        return setup
    }

    @Test("裝了 statusline 包裝:context 百分比取自 statusline;模型與 effort 取自主機回報")
    func statusLineFileGivesContext() async throws {
        let setup = try await Self.opened(statusFile: "statusline-default-idle", contextPercent: 37.4)
        await setup.model.refreshControls()

        #expect(setup.model.header.progress.contextPercent == 37)
        #expect(setup.model.modelName == nil, "沒有 reader 時不從 statusline 檔讀模型")
    }
}
