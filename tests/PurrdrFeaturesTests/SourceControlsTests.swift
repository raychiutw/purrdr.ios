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
        features: Set<HostServiceFeature>? = [.agentSourceControls], reported: ReportedAgentControls = controls(), readOnly: Bool = false
    ) async -> Setup {
        let fake = FakeHostConnection()
        await fake.stub(.snapshot, HostSnapshot(version: "", agents: [chat(capabilities, status: status)]))
        await fake.setAdvertisedFeatures(features)
        await fake.setAgentControls(reported)
        await fake.setReadOnlyDevice(readOnly)
        let page = HostServiceProtocol.ConversationPage(
            reset: true, messages: [ConversationHostReferenceTests.json("m1")], cursor: "c1")
        let host = ReferenceHost(base: fake, openPages: [page, page])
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

    @Test("主機明確沒宣告 agent_source_controls:控制項不顯示、不提示更新,一個請求都不送;herdr 的旗標不算")
    func notAdvertised() async {
        let setup = await Self.opened(features: [.agentControls, .agentControlsSwitch, .agentControlsSwitchWorking])

        #expect(await setup.fake.agentControlsReads.isEmpty)
        #expect(!setup.model.controls.needsHostUpdate)
        #expect(!setup.model.showsModelCapsule)
        #expect(!setup.model.supportsPermissionMode)
        #expect(setup.model.effortRow == nil)
        await setup.model.setPermissionMode(.plan)
        #expect(await setup.fake.agentControlSwitches.isEmpty)
        setup.model.draft = "/model"
        await setup.model.send()
        #expect(!setup.model.showsModelSheet)
    }

    @Test("重連後能力消失:控制項收起、不提示,待生效提示清掉")
    func capabilityDisappears() async throws {
        let setup = await Self.pendingModelSwitch()

        await setup.fake.setAdvertisedFeatures([.agentControls])
        await setup.model.refreshControls()

        #expect(!setup.model.showsModelCapsule)
        #expect(!setup.model.controls.needsHostUpdate)
        #expect(setup.model.nextTurnTarget(of: .model) == nil)
    }

    @Test("切換時還不知道主機支不支援:算連線失敗,不說要更新;重連後可再切")
    func switchWhileSupportUnknown() async {
        let setup = await Self.opened()
        await setup.fake.setAgentControlsSwitch(
            Self.result(.effort, "high", .switched, controls: Self.controls(effort: "high")))
        await setup.fake.setAdvertisedFeatures(nil)

        await setup.model.chooseEffort(named: "high")

        #expect(setup.model.controlSwitchFailure?.kind == .requestFailed)
        #expect(!setup.model.controlSwitchNeedsHostUpdate)
        #expect(await setup.fake.agentControlSwitches.isEmpty)
        await setup.fake.setAdvertisedFeatures([.agentSourceControls])
        await setup.model.chooseEffort(named: "high")
        #expect(setup.model.controlSwitchFailure == nil)
        #expect(await setup.fake.agentControlSwitches.map(\.value) == ["high"])
    }

    @Test("切換回過需要更新:重新讀到能力後清掉")
    func updateRequiredClearsAfterReread() async {
        let setup = await Self.opened()
        await setup.fake.setAgentControlsSwitch(.updateRequired)
        await setup.model.chooseEffort(named: "high")
        #expect(setup.model.controlSwitchNeedsHostUpdate)

        await setup.fake.agentControlsStub.setAdvertisesSwitch(true)
        await setup.model.refreshControls()

        #expect(!setup.model.controlSwitchNeedsHostUpdate)
        #expect(setup.model.modelChoiceLock == nil)
    }

    enum Lock: Sendable, CaseIterable { case readOnly, waiting }

    @Test("沒有模型清單且不能切:推理強度列仍在、停用", arguments: Lock.allCases)
    func effortRowVisibleWhenLocked(_ lock: Lock) async {
        let setup = await Self.opened(
            status: lock == .waiting ? .blocked : .idle, reported: Self.controls(modelOptions: nil), readOnly: lock == .readOnly)

        #expect(setup.model.effortRow == .init(isEnabled: false))
        #expect(setup.model.effortDisplayName != nil)
    }

    @Test("沒有模型清單、可以切:推理強度列可用;沒有推理強度值就不列")
    func effortRowEnabledOrHidden() async {
        let enabled = await Self.opened(reported: Self.controls(modelOptions: nil))
        #expect(enabled.model.effortRow == .init(isEnabled: true))

        let none = await Self.opened(reported: Self.controls(effortOptions: []))
        #expect(none.model.effortRow == nil)
    }

    private static func pendingModelSwitch(status: AgentStatus = .idle) async -> Setup {
        let setup = await opened(status: status)
        await setup.fake.setAgentControlsSwitch(result(.model, "nova-2", .nextTurn, controls: controls()))
        if let target = setup.model.modelChoices.last { await setup.model.chooseModel(target) }
        return setup
    }

    private static func observe(_ status: AgentStatus, _ setup: Setup, reference: String = "ref-1") async {
        var agent = chat([.read, .send], status: status)
        agent.conversationReference = reference
        await setup.fake.stub(.snapshot, HostSnapshot(version: "", agents: [agent]))
        await setup.model.poll()
        await setup.model.refreshControls()
    }

    @Test("值變成讀不出或沒有這項控制:待生效提示清掉", arguments: [ReportedControl.State.unknown, .unsupported])
    func pendingClearsWhenValueGone(_ state: ReportedControl.State) async {
        let setup = await Self.pendingModelSwitch()
        #expect(setup.model.nextTurnTarget(of: .model) == "Nova 2")
        var reported = Self.controls()
        reported.model = ReportedControl(state: state)

        await setup.fake.setAgentControls(reported)
        await setup.model.refreshControls()

        #expect(setup.model.nextTurnTarget(of: .model) == nil)
    }

    @Test("換了 session:待生效提示清掉")
    func pendingClearsOnNewSession() async {
        let setup = await Self.pendingModelSwitch()

        await Self.observe(.idle, setup, reference: "ref-2")

        #expect(setup.model.nextTurnTarget(of: .model) == nil)
    }

    @Test("同一項又切換(沒成功也算):舊的提示清掉")
    func pendingClearsOnNewSwitch() async {
        let setup = await Self.pendingModelSwitch()
        await setup.fake.setAgentControlsSwitch(.failure(HostServiceError.connectionLost))

        if let target = setup.model.modelChoices.first { await setup.model.chooseModel(target) }

        #expect(setup.model.nextTurnTarget(of: .model) == nil)
    }

    @Test("下一輪跑完主機仍回舊值:清掉提示、顯示實際值")
    func pendingClearsAfterNextTurn() async {
        let setup = await Self.pendingModelSwitch()

        await Self.observe(.working, setup)
        await Self.observe(.blocked, setup)
        #expect(setup.model.nextTurnTarget(of: .model) == "Nova 2")
        await Self.observe(.idle, setup)

        #expect(setup.model.nextTurnTarget(of: .model) == nil)
        #expect(setup.model.controls.modelID == "nova-1")
    }

    @Test("工作中切的:這一輪結束不算,下一輪結束才清")
    func pendingSurvivesCurrentTurn() async {
        let setup = await Self.pendingModelSwitch(status: .working)

        await Self.observe(.done, setup)
        #expect(setup.model.nextTurnTarget(of: .model) == "Nova 2")
        await Self.observe(.working, setup)
        await Self.observe(.done, setup)

        #expect(setup.model.nextTurnTarget(of: .model) == nil)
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
        #expect(setup.model.effortRow == .init(isEnabled: true))
    }

    @Test("沒有推理強度的模型:不能選推理強度")
    func withoutEffort() async {
        let setup = await Self.opened(reported: Self.controls(effortOptions: []))

        #expect(setup.model.effortRow == nil)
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
        #expect(model.effortRow == .init(isEnabled: false))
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

    @Test("來源拒絕:設定沒改,可以再試;結果不明:可能已經改了,不提供重送", arguments: [
        (AgentControlSwitchResult.Reason.refused, ControlSwitchFailure.Kind.refused, true),
        (.unconfirmed, .unconfirmed, false),
    ])
    func sourceFailures(_ reason: AgentControlSwitchResult.Reason, _ kind: ControlSwitchFailure.Kind, _ canRetry: Bool) async {
        let setup = await Self.opened()
        await setup.fake.setAgentControlsSwitch(.result(AgentControlSwitchResult(
            control: .effort, requested: "high", outcome: .notApplied, reason: reason, controls: Self.controls())))

        await setup.model.chooseEffort(named: "high")
        await setup.model.refreshControls()

        #expect(setup.model.controlSwitchFailure?.kind == kind)
        #expect(setup.model.controlSwitchFailure?.canRetry == canRetry)
        #expect(setup.model.nextTurnTarget(of: .effort) == nil)
        #expect(await setup.fake.agentControlSwitches.count == 1)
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
