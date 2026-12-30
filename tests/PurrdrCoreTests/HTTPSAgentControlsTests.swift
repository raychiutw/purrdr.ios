import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 主機的 Agent 控制狀態(`agent.controls`,#1406、purrdr.host#344):app 只讀結構化欄位,不解析畫面或對話紀錄。
@Suite("HTTPS 主機的 Agent 控制狀態")
struct HTTPSAgentControlsTests {
    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    private static func start(features: [String]?, reply: String? = nil) async throws -> FakeHostService {
        var settings = FakeHostService.Settings(hostServiceVersion: "0.25.0")
        settings.features = features
        if let reply { settings.usageReplies = ["agent.controls": [reply]] }
        return try await FakeHostService.start(settings)
    }

    @Test("宣告 agent_controls:送 agent.controls 帶 pane_id,回應轉成型別化的值")
    func readsControls() async throws {
        let service = try await Self.start(features: ["agent_controls"])
        defer { Task { await service.stop() } }

        let controls = try await Self.connection(service).agentControls(paneID: "w1:p1", source: .herdrPane)

        #expect(controls.model == ReportedControl(state: .known, value: "claude-opus-5-5"))
        #expect(controls.effort.knownValue == "medium")
        #expect(controls.permissionMode.knownValue == "acceptEdits")
        #expect(controls.permissionModeOptions == ["normal", "acceptEdits", "plan"])
        #expect(controls.effortOptionsSource == "default")
        let sent = service.messages(ofType: "agent.controls")
        #expect(sent.count == 1)
        #expect(sent.first?["pane_id"] as? String == "w1:p1")
    }

    @Test("沒宣告 agent_controls:丟需要更新主機服務,不送任何訊息、不退回讀畫面")
    func withoutCapabilityDoesNotFallBack() async throws {
        let service = try await Self.start(features: ["conversation_channel"])
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.self) {
            _ = try await Self.connection(service).agentControls(paneID: "w1:p1", source: .herdrPane)
        }

        #expect(service.messages(ofType: "agent.controls").isEmpty)
        #expect(service.messages(ofType: "pane.read").isEmpty)
    }

    @Test("主機回 unknown 與不認得的 state:都當 unknown,並列在 unknownControls 供診斷")
    func unknownStates() async throws {
        let reply = #"{"type":"agent.controls.result","agent":"claude","model":{"state":"unknown"},"effort":{"state":"future-state"},"permission_mode":{"state":"known","value":"plan","source":"screen"},"permission_mode_options":["normal","acceptEdits","plan"],"effort_options":[]}"#
        let service = try await Self.start(features: ["agent_controls"], reply: reply)
        defer { Task { await service.stop() } }

        let controls = try await Self.connection(service).agentControls(paneID: "w1:p1", source: .herdrPane)

        #expect(controls.model.state == .unknown)
        #expect(controls.effort.state == .unknown)
        #expect(controls.unknownControls == ["model", "effort"])
    }

    @Test("Pane 不在:主機回錯誤,丟出(app 沿用上次的值)")
    func errorIsThrown() async throws {
        let reply = #"{"type":"error","code":"herdr_error","message":"pane not found"}"#
        let service = try await Self.start(features: ["agent_controls"], reply: reply)
        defer { Task { await service.stop() } }

        await #expect(throws: (any Error).self) {
            _ = try await Self.connection(service).agentControls(paneID: "w9:p9", source: .herdrPane)
        }
    }

    // MARK: - agent.controls.switch(#1407)

    private static let busyReply = #"{"type":"agent.controls.switch.result","control":"model","requested":"Sonnet 5.5","outcome":"busy","reason":"working","controls":{"agent":"claude","model":{"state":"known","value":"claude-opus-5-5","source":"transcript"},"effort":{"state":"known","value":"medium","source":"transcript"},"permission_mode":{"state":"known","value":"normal","source":"screen"},"permission_mode_options":["normal","acceptEdits","plan"],"effort_options":["low","medium"],"effort_options_source":"default"}}"#

    @Test("宣告 agent_controls_switch:送出 pane、控制種類、目標與 expected_session,結果(含內嵌 controls)轉成型別化的值")
    func switchesControl() async throws {
        let service = try await FakeHostService.start({
            var settings = FakeHostService.Settings(hostServiceVersion: "0.25.0")
            settings.features = ["agent_controls_switch"]
            settings.usageReplies = ["agent.controls.switch": [Self.busyReply]]
            return settings
        }())
        defer { Task { await service.stop() } }

        let result = try await Self.connection(service).switchAgentControl(
            paneID: "w1:p1", control: .model, value: "Sonnet 5.5", expecting: SendExpectation(session: "s1"), source: .herdrPane)

        #expect(result.outcome == .busy && result.reason == .working && result.control == .model && result.requested == "Sonnet 5.5")
        #expect(result.controls.model.knownValue == "claude-opus-5-5")
        let sent = try #require(service.messages(ofType: "agent.controls.switch").first)
        #expect(sent["pane_id"] as? String == "w1:p1")
        #expect(sent["control"] as? String == "model")
        #expect(sent["value"] as? String == "Sonnet 5.5")
        #expect(sent["expected_session"] as? String == "s1")
    }

    @Test("沒宣告 agent_controls_switch:丟需要更新主機服務、不送任何訊息;hostAdvertises 回 false")
    func switchWithoutCapability() async throws {
        let service = try await Self.start(features: ["agent_controls"])
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        await #expect(throws: HostServiceError.self) {
            _ = try await connection.switchAgentControl(paneID: "w1:p1", control: .effort, value: "high", expecting: SendExpectation(), source: .herdrPane)
        }

        #expect(service.messages(ofType: "agent.controls.switch").isEmpty)
        #expect(await connection.hostAdvertises(.agentControlsSwitch) == false)
    }

    @Test("只宣告 agent_source_controls(沒有 herdr 的 agent_controls 旗標):讀取與切換照樣送出")
    func sourceControlsAlone() async throws {
        let service = try await FakeHostService.start({
            var settings = FakeHostService.Settings(hostServiceVersion: "0.31.0")
            settings.features = ["agent_source_controls"]
            settings.usageReplies = ["agent.controls.switch": [Self.busyReply]]
            return settings
        }())
        defer { Task { await service.stop() } }
        let connection = Self.connection(service)

        _ = try await connection.switchAgentControl(paneID: "orca:demo-1", control: .effort, value: "high", expecting: SendExpectation(), source: .conversationSource)
        // 假主機沒有設定 agent.controls 的回應:只看請求有沒有送出。
        _ = try? await connection.agentControls(paneID: "orca:demo-1", source: .conversationSource)

        #expect(service.messages(ofType: "agent.controls.switch").count == 1)
        #expect(service.messages(ofType: "agent.controls").count == 1)

        // herdr 的 Pane 只看 herdr 的旗標,`agent_source_controls` 不算。
        await #expect(throws: HostServiceError.self) {
            _ = try await connection.agentControls(paneID: "w1:p1", source: .herdrPane)
        }
        #expect(service.messages(ofType: "agent.controls").count == 1)
    }

    // MARK: - 其他對話來源(purrdr.ios#1712、purrdr.host#523)

    private static func sourceReply(modelOptions: String?) -> String {
        let options = modelOptions.map { #","model_options":\#($0)"# } ?? ""
        return #"{"type":"agent.controls.result","agent":"claude","model":{"state":"known","value":"a"},"effort":{"state":"unsupported"},"permission_mode":{"state":"unsupported"},"permission_mode_options":[],"effort_options":[]\#(options)}"#
    }

    enum ModelList: CaseIterable, Sendable { case listed, empty, omitted }

    @Test("model_options:清單照原值、空的是不能切、省略是主機沒有清單", arguments: ModelList.allCases)
    func readsModelOptions(_ list: ModelList) async throws {
        let (wire, expected): (String?, [ReportedModelOption]?) = switch list {
        case .listed: (#"[{"value":"a","display":"Model A"}]"#, [ReportedModelOption(value: "a", display: "Model A")])
        case .empty: ("[]", [])
        case .omitted: (nil, nil)
        }
        let service = try await Self.start(features: ["agent_source_controls"], reply: Self.sourceReply(modelOptions: wire))
        defer { Task { await service.stop() } }

        let controls = try await Self.connection(service).agentControls(paneID: "n:chat-1", source: .conversationSource)

        #expect(controls.modelOptions == expected)
    }

    @Test("下一輪生效:outcome 是 nextTurn,內嵌的 controls 仍是舊值並帶清單(同步來的協定範例)")
    func switchNextTurn() async throws {
        let example = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/examples/server.agent-controls-switch-result-next-turn.json")
        let reply = try String(contentsOf: example, encoding: .utf8)
        let service = try await Self.start(features: ["agent_source_controls"])
        defer { Task { await service.stop() } }
        service.update { $0.usageReplies = ["agent.controls.switch": [reply]] }

        let result = try await Self.connection(service).switchAgentControl(
            paneID: "n:chat-1", control: .model, value: "claude-haiku-5-5", expecting: SendExpectation(), source: .conversationSource)

        #expect(result.outcome == .nextTurn)
        #expect(result.controls.model.knownValue == "claude-opus-5-5")
        #expect(result.controls.modelOptions?.map(\.value) == ["claude-opus-5-5", "claude-haiku-5-5"])
    }

    @Test("來源拒絕與結果不明各有自己的原因", arguments: [
        ("refused", AgentControlSwitchResult.Reason.refused), ("unconfirmed", .unconfirmed),
    ])
    func sourceReasons(_ wire: String, _ reason: AgentControlSwitchResult.Reason) async throws {
        let reply = Self.busyReply.replacingOccurrences(of: #""outcome":"busy","reason":"working""#, with: #""outcome":"not_applied","reason":"\#(wire)""#)
        let service = try await Self.start(features: ["agent_source_controls"])
        defer { Task { await service.stop() } }
        service.update { $0.usageReplies = ["agent.controls.switch": [reply]] }

        let result = try await Self.connection(service).switchAgentControl(
            paneID: "n:chat-1", control: .model, value: "b", expecting: SendExpectation(), source: .conversationSource)

        #expect(result.outcome == .notApplied)
        #expect(result.reason == reason)
    }

    // MARK: - Ultracode(purrdr.ios#1448)

    private static let ultracodeReply = #"{"type":"agent.controls.switch.result","control":"ultracode","requested":"on","outcome":"switched","controls":{"agent":"claude","model":{"state":"known","value":"claude-opus-5-5","source":"transcript"},"effort":{"state":"known","value":"medium","source":"transcript"},"permission_mode":{"state":"known","value":"normal","source":"screen"},"permission_mode_options":["normal"],"effort_options":["low"],"ultracode":{"state":"known","value":"on","source":"screen"}}}"#

    @Test("宣告 agent_controls_ultracode:送 control ultracode 與 on,結果內嵌的 ultracode 轉成型別化的值")
    func switchesUltracode() async throws {
        let service = try await FakeHostService.start({
            var settings = FakeHostService.Settings(hostServiceVersion: "0.26.0")
            settings.features = ["agent_controls_switch", "agent_controls_ultracode"]
            settings.usageReplies = ["agent.controls.switch": [Self.ultracodeReply]]
            return settings
        }())
        defer { Task { await service.stop() } }

        let result = try await Self.connection(service).switchAgentControl(
            paneID: "w1:p1", control: .ultracode, value: "on", expecting: SendExpectation(session: "s1"), source: .herdrPane)

        #expect(result.outcome == .switched && result.control == .ultracode)
        #expect(result.controls.ultracode == ReportedControl(state: .known, value: "on"))
        let sent = try #require(service.messages(ofType: "agent.controls.switch").first)
        #expect(sent["control"] as? String == "ultracode" && sent["value"] as? String == "on")
    }

    @Test("沒宣告 agent_controls_ultracode(即使有 agent_controls_switch):不送訊息,丟需要更新主機服務")
    func ultracodeWithoutCapability() async throws {
        let service = try await Self.start(features: ["agent_controls", "agent_controls_switch"])
        defer { Task { await service.stop() } }

        await #expect(throws: HostServiceError.self) {
            _ = try await Self.connection(service).switchAgentControl(paneID: "w1:p1", control: .ultracode, value: "on", expecting: SendExpectation(), source: .herdrPane)
        }

        #expect(service.messages(ofType: "agent.controls.switch").isEmpty)
    }

    @Test("舊主機的 agent.controls 沒有 ultracode 欄位:是 nil(不支援,不顯示)")
    func oldHostHasNoUltracode() async throws {
        let service = try await Self.start(features: ["agent_controls"])
        defer { Task { await service.stop() } }
        #expect(try await Self.connection(service).agentControls(paneID: "w1:p1", source: .herdrPane).ultracode == nil)
    }
}

/// 共用案例(`agent-controls-cases.json`,purrdr.host#344):app 讀主機回報的結構化欄位,與案例期望的目前值、可選項一致。
/// 優先序只在主機;這裡確認 app 型別沒有漏欄位、不重算。
@Suite("共用案例:app 讀主機的 Agent 控制狀態")
struct AgentControlsSharedCasesTests {
    private static func cases() throws -> [[String: Any]] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/agent-controls-cases.json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(root["cases"] as? [[String: Any]])
    }

    @Test("每個案例的期望值(解碼成 agent.controls.result)原樣進到 ReportedAgentControls")
    func expectedValuesAreReadAsIs() throws {
        let all = try Self.cases()
        #expect(!all.isEmpty)
        for item in all {
            var expect = try #require(item["expect"] as? [String: Any])
            expect["type"] = "agent.controls.result"
            expect["request_id"] = "r1"
            let data = try JSONSerialization.data(withJSONObject: expect)
            let message = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: data)
            guard case .agentControlsResult(let result) = message else {
                Issue.record("\(item["name"] ?? "")"); continue
            }
            let reported = ReportedAgentControls(result)
            let name = "\(item["name"] ?? "")"
            for (key, control) in [("model", reported.model), ("effort", reported.effort), ("permission_mode", reported.permissionMode)] {
                let wire = try #require(expect[key] as? [String: Any], Comment(rawValue: name))
                let state = wire["state"] as? String
                #expect(control.state == (state == "known" ? .known : state == "unsupported" ? .unsupported : .unknown), Comment(rawValue: name))
                #expect(control.value == wire["value"] as? String, Comment(rawValue: name))
                #expect(control.display == wire["display"] as? String, Comment(rawValue: name))
            }
            #expect(reported.permissionModeOptions == expect["permission_mode_options"] as? [String], Comment(rawValue: name))
            #expect(reported.effortOptions == expect["effort_options"] as? [String] ?? [], Comment(rawValue: name))
            #expect(reported.effortOptionsSource == expect["effort_options_source"] as? String, Comment(rawValue: name))
        }
    }
}
