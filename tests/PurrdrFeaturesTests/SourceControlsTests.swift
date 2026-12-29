import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 其他對話來源聊天的模型、推理強度與權限模式(#1712):只看能力(`send`、`agent_source_controls`),不認來源名稱。
@MainActor
@Suite("其他對話來源:模型、推理強度、權限模式")
struct SourceControlsTests {
    typealias ReferenceHost = ConversationHostReferenceTests.ReferenceHost

    private static let paneID = "n:chat-1"
    private static let options = [
        ReportedModelOption(value: "nova-1", display: "Nova 1"),
        ReportedModelOption(value: "nova-2", display: "Nova 2"),
    ]

    private static func controls(
        model: String = "nova-1", effort: String = "medium", mode: String = "normal",
        modelOptions: [ReportedModelOption]? = options, effortOptions: [String] = ["low", "medium", "high"]
    ) -> ReportedAgentControls {
        ReportedAgentControls(
            model: ReportedControl(state: .known, value: model, display: model == "nova-2" ? "Nova 2" : "Nova 1"),
            effort: ReportedControl(state: effortOptions.isEmpty ? .unsupported : .known, value: effortOptions.isEmpty ? nil : effort),
            permissionMode: ReportedControl(state: .known, value: mode),
            permissionModeOptions: ["normal", "plan"], effortOptions: effortOptions, modelOptions: modelOptions)
    }

    private static func chat(_ capabilities: Set<ConversationCapability>, status: AgentStatus) -> Agent {
        Agent(
            paneID: paneID, workspaceID: nil, kind: "claude", status: status, userTitle: "Seeds",
            conversationReference: "ref-1", source: ConversationSource(id: "nimbus", name: "Nimbus", capabilities: capabilities))
    }

    private struct Setup {
        var model: ConversationModel
        var fake: FakeHostConnection
    }

    private static func opened(
        capabilities: Set<ConversationCapability> = [.read, .send], status: AgentStatus = .idle,
        features: Set<HostServiceFeature>? = [.agentSourceControls], reported: ReportedAgentControls = controls()
    ) async -> Setup {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [chat(capabilities, status: status)]))
        await fake.setAdvertisedFeatures(features)
        await fake.setAgentControls(reported)
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        let host = ReferenceHost(base: fake, openPages: [page])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: paneID,
            knownSessionID: nil, knownAgent: chat(capabilities, status: status), cache: InMemoryConversationCache(),
            clock: TestClock().clock)
        await model.poll()
        await model.refreshControls()
        return Setup(model: model, fake: fake)
    }

    private static func result(
        _ control: AgentControlKind, _ value: String, _ outcome: AgentControlSwitchResult.Outcome,
        controls: ReportedAgentControls
    ) -> AgentControlsStub.SwitchReply {
        .result(AgentControlSwitchResult(control: control, requested: value, outcome: outcome, controls: controls))
    }

    @Test("有送出能力且主機宣告:讀得到目前值,可選模型只有來源回報的")
    func readsSourceControls() async {
        let setup = await Self.opened()

        #expect(setup.model.showsModelCapsule)
        #expect(setup.model.supportsPermissionMode)
        #expect(setup.model.modelName == "Nova 1")
        #expect(setup.model.modelChoices.map(\.id) == ["nova-1", "nova-2"])
        #expect(setup.model.modelChoices.map(\.name) == ["Nova 1", "Nova 2"])
        #expect(setup.model.canChooseModel)
        #expect(!setup.model.agentLacksModelChoice)
    }

    @Test("主機明確沒宣告 agent_source_controls:一個請求都不送,提示更新;herdr 的旗標不算")
    func notAdvertised() async {
        let setup = await Self.opened(features: [.agentControls, .agentControlsSwitch, .agentControlsSwitchWorking])

        #expect(await setup.fake.agentControlsReads.isEmpty)
        #expect(setup.model.controls.needsHostUpdate)
        await setup.model.setPermissionMode(.plan)
        #expect(await setup.fake.agentControlSwitches.isEmpty)
    }

    @Test("還不知道主機支不支援:不送請求,也不提示更新")
    func unknownSupport() async {
        let setup = await Self.opened(features: nil)

        #expect(await setup.fake.agentControlsReads.isEmpty)
        #expect(!setup.model.controls.needsHostUpdate)
        #expect(!setup.model.showsModelCapsule)
    }

    @Test("來源沒給模型清單:只顯示目前模型、不拿內建目錄,推理強度仍可切")
    func withoutModelOptions() async {
        let setup = await Self.opened(reported: Self.controls(modelOptions: nil))

        #expect(setup.model.modelName == "Nova 1")
        #expect(setup.model.modelChoices.isEmpty)
        #expect(setup.model.unlistedModel == nil)
        #expect(!setup.model.canChooseModel)
        #expect(!setup.model.agentLacksModelChoice)
        #expect(setup.model.canChooseEffort)
    }

    @Test("沒有推理強度的模型:不能選推理強度")
    func withoutEffort() async {
        let setup = await Self.opened(reported: Self.controls(effortOptions: []))

        #expect(!setup.model.canChooseEffort)
    }

    @Test("切模型送來源的原值,立即生效就更新目前值")
    func modelSwitchedImmediately() async throws {
        let setup = await Self.opened()
        await setup.fake.setAgentControlsSwitch(
            Self.result(.model, "nova-2", .switched, controls: Self.controls(model: "nova-2")))

        let target = try #require(setup.model.modelChoices.last)
        await setup.model.chooseModel(target)

        #expect(await setup.fake.agentControlSwitches.map(\.value) == ["nova-2"])
        #expect(setup.model.controls.modelID == "nova-2")
        #expect(setup.model.nextTurnTarget(of: .model) == nil)
        #expect(setup.model.controlSwitchFailure == nil)
    }

    @Test("下一輪生效:目前值不變、不算失敗,主機回報新值後提示消失")
    func nextTurn() async throws {
        let setup = await Self.opened()
        await setup.fake.setAgentControlsSwitch(Self.result(.model, "nova-2", .nextTurn, controls: Self.controls()))

        let target = try #require(setup.model.modelChoices.last)
        await setup.model.chooseModel(target)

        #expect(setup.model.controls.modelID == "nova-1")
        #expect(setup.model.controlSwitchFailure == nil)
        #expect(setup.model.nextTurnTarget(of: .model) == "Nova 2")
        await setup.model.refreshControls()
        #expect(setup.model.nextTurnTarget(of: .model) == "Nova 2")
        await setup.fake.setAgentControls(Self.controls(model: "nova-2"))
        await setup.model.refreshControls()
        #expect(setup.model.nextTurnTarget(of: .model) == nil)
    }

    @Test("唯讀裝置:看得到目前值,不能切換、不送請求")
    func readOnlyDevice() async {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [Self.chat([.read, .send], status: .idle)]))
        await fake.setAdvertisedFeatures([.agentSourceControls])
        await fake.setAgentControls(Self.controls())
        await fake.setReadOnlyDevice(true)
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        let host = ReferenceHost(base: fake, openPages: [page])
        let model = ConversationModel(
            client: HerdrClient(connection: host), transcripts: TranscriptReader(connection: host), paneID: Self.paneID,
            knownSessionID: nil, knownAgent: Self.chat([.read, .send], status: .idle), cache: InMemoryConversationCache(),
            clock: TestClock().clock)
        await model.poll()
        await model.refreshControls()

        #expect(model.isReadOnly)
        #expect(model.modelName == "Nova 1")
        #expect(!model.canChooseModel)
        #expect(!model.canChooseEffort)
        #expect(model.permissionModeLock == .readOnlyDevice)
        await model.setPermissionMode(.plan)
        #expect(await fake.agentControlSwitches.isEmpty)
    }

    @Test("工作中不預先停用,由主機回報")
    func workingIsNotLocked() async {
        let setup = await Self.opened(status: .working)

        #expect(setup.model.modelChoiceLock == nil)
        #expect(setup.model.permissionModeLock == nil)
    }

    @Test("結果不明:不自動重送")
    func unknownResultIsNotResent() async {
        let setup = await Self.opened()
        await setup.fake.setAgentControlsSwitch(.failure(HostServiceError.connectionLost))

        await setup.model.chooseEffort(named: "high")
        await setup.model.refreshControls()

        #expect(await setup.fake.agentControlSwitches.count == 1)
        #expect(setup.model.controlSwitchFailure?.kind == .requestFailed)
    }

    @Test("/model、/effort:能力有才開 sheet", arguments: ["/model", "/effort"])
    func slashOpensSheet(_ text: String) async {
        let setup = await Self.opened()
        setup.model.draft = text

        await setup.model.send()

        #expect(setup.model.showsModelSheet)
    }

    @Test("主機沒宣告時 /model 照一般文字送出、不開 sheet")
    func slashWithoutCapability() async {
        let setup = await Self.opened(features: [.agentControls])
        setup.model.draft = "/model"

        await setup.model.send()

        #expect(!setup.model.showsModelSheet)
    }
}
