import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 記下送出的建立請求,依序回指定的結果。
private actor FakeCreator: SourceCreating {
    private var replies: [Result<CreationResult, HostServiceError>]
    private(set) var requests: [CreationRequest] = []

    private let notSent: HostServiceError?

    init(_ replies: [Result<CreationResult, HostServiceError>] = [], notSent: HostServiceError? = nil) {
        self.replies = replies
        self.notSent = notSent
    }

    func creationCatalog() async throws -> CreationCatalog? { nil }

    func create(_ request: CreationRequest) async throws -> CreationResult {
        requests.append(request)
        if let notSent { throw CreationNotSent(notSent) }
        return try replies.removeFirst().get()
    }
}

/// 虛構的來源:app 只看回報的能力,不認名稱。
private func source(
    offers: [CreationOffer] = [.init(kind: "project"), .init(kind: "bot"), .init(kind: "bot_group")],
    projects: [CreationProject] = [.init(id: "p1", name: "garden", workspaces: [.init(id: "w1", name: "main")])],
    bots: [CreationChoice] = (1...33).map { CreationChoice(id: "b\($0)", name: "Bot \($0)") }
) -> CreationSource {
    let options = AgentLaunchOptions(
        kind: "helper",
        models: [.init(value: "big", display: "Big", defaultEffort: "low", efforts: [.init(value: "low", display: "Low")])],
        defaultModel: "big")
    return CreationSource(
        id: "nimbus", name: "Nimbus", offers: offers, projects: projects,
        agents: [.init(id: "gone", name: "Gone", unavailable: .agentNotInstalled), .init(id: "helper", name: "Helper", options: options)],
        bots: bots, permissionModes: [.init(id: "ask", name: "Ask")], openModes: [.chat, .terminal])
}

private let project = NewItemChoice.source(sourceID: "nimbus", kind: .project)
private let bot = NewItemChoice.source(sourceID: "nimbus", kind: .bot)
private let group = NewItemChoice.source(sourceID: "nimbus", kind: .botGroup)

@Suite("按「＋」能新增什麼")
struct NewItemPlanTests {
    @Test("主機沒有這項能力或沒有來源:照原本的新增聊天", arguments: ["herdr", nil])
    func noCapability(_ chatToolName: String?) {
        #expect(NewItemPlan.make(chatToolName: chatToolName, catalog: nil) == .existing)
        #expect(NewItemPlan.make(chatToolName: chatToolName, catalog: .init(sources: [])) == .existing)
    }

    @Test("兩個工具都能新增:依工具分段並顯示名稱")
    func bothTools() {
        let plan = NewItemPlan.make(chatToolName: "herdr", catalog: .init(sources: [source()]))

        #expect(plan == .menu([
            .init(id: "chat", title: "herdr", entries: [.init(.chat)]),
            .init(id: "source.nimbus", title: "Nimbus", entries: [.init(project), .init(bot), .init(group)]),
        ]))
    }

    @Test("只有其他來源:直接列它的種類,不顯示工具名稱")
    func sourceOnly() {
        let plan = NewItemPlan.make(chatToolName: nil, catalog: .init(sources: [source()]))

        #expect(plan == .menu([.init(id: "source.nimbus", title: nil, entries: [.init(project), .init(bot), .init(group)])]))
    }

    @Test("只有一種能新增:不出選單,用不了的帶著原因")
    func onlyOne() {
        let only = source(offers: [.init(kind: "project"), .init(kind: "bot", unavailable: .featureDisabled)])
        let plan = NewItemPlan.make(chatToolName: nil, catalog: .init(sources: [only]))

        #expect(plan == .single(project, unavailable: [.init(bot, unavailable: .featureDisabled)]))
        #expect(plan.offers(project))
        #expect(!plan.offers(bot))
        #expect(!plan.offers(.chat))
    }

    @Test("不認得的種類略過;只剩不認得的就照原本的流程")
    func unknownKinds() {
        let mixed = source(offers: [.init(kind: "spaceship"), .init(kind: "bot")])
        #expect(NewItemPlan.make(chatToolName: nil, catalog: .init(sources: [mixed])) == .single(bot, unavailable: []))
        let unknown = source(offers: [.init(kind: "spaceship")])
        #expect(NewItemPlan.make(chatToolName: "herdr", catalog: .init(sources: [unknown])) == .existing)
    }
}

@MainActor
@Suite("在其他來源新增")
struct SourceCreationModelTests {
    private func model(
        _ kind: CreationKind, _ creator: FakeCreator, source value: CreationSource? = nil, readOnly: Bool = false
    ) -> SourceCreationModel {
        SourceCreationModel(
            kind: kind, source: value ?? source(), creator: creator, isReadOnlyDevice: { readOnly },
            makeID: SequenceID().next)
    }

    @Test("接手建好的工作區後改選別的,清單重讀不蓋回")
    func adoptedOnlyOnce() async {
        let creator = FakeCreator([
            .success(.agentNotStarted(
                project: .init(id: "p1", name: "garden", workspaces: []), workspace: .init(id: "w9", name: "new one")))
        ])
        let model = model(.project, creator)
        _ = await model.submit()
        #expect(model.workspaceID == "w9")

        model.workspaceID = "w1"
        model.update(source())

        #expect(model.workspaceID == "w1")
        #expect(model.selectedProject?.workspaces.map(\.id) == ["w1", "w9"])
    }

    @Test("命令列的第一則訊息沒送到:留在表單上顯示,開啟時不寫進草稿")
    func terminalUndelivered() async {
        let creator = FakeCreator([.success(.created(paneID: "nimbus:1", firstMessageDelivered: false))])
        let model = model(.project, creator)
        model.openMode = .terminal
        model.message = "Water the beds."

        #expect(await model.submit() == nil)

        #expect(model.undelivered == .init(paneID: "nimbus:1", message: "Water the beds."))
        #expect(!model.canSubmit)
        #expect(model.openUndelivered() == .init(paneID: "nimbus:1", unsentMessage: nil))
    }

    @Test("主機可能蓋過推理強度時要提示")
    func effortMayBeIgnored() {
        var value = source()
        value.agents = value.agents.map { agent in
            var agent = agent
            agent.options?.effortMayBeIgnored = true
            return agent
        }

        #expect(model(.project, FakeCreator(), source: value).effortMayBeIgnored)
    }

    @Test("功能關閉或 Agent 沒安裝:重讀清單", arguments: [CreationResult.featureDisabled, .agentNotInstalled])
    func reloadsAfterRefusal(_ result: CreationResult) async {
        let off = source(offers: [.init(kind: "bot", unavailable: .featureDisabled)])
        let model = SourceCreationModel(
            kind: .bot, source: source(), creator: FakeCreator([.success(result)]), isReadOnlyDevice: { false },
            reload: { off })
        model.name = "Keeper"

        _ = await model.submit()

        #expect(model.unavailableReason != nil)
        #expect(!model.canSubmit)
    }

    @Test("沒選模型與推理強度就不送;Agent 沒安裝的不會被預選")
    func defaultsAreNotSent() async {
        let creator = FakeCreator([.success(.created(paneID: "nimbus:1", firstMessageDelivered: true))])
        let model = model(.project, creator)

        let created = await model.submit()

        #expect(created == .init(paneID: "nimbus:1", unsentMessage: nil))
        #expect(await creator.requests == [.init(requestID: "id-1", sourceID: "nimbus", item: .project(.init(
            location: .project(id: "p1"), workspace: .new, agent: "helper", openMode: .chat)))])
    }

    @Test("加入的資料夾沒有工作區可選")
    func folderHasNoWorkspace() async {
        let creator = FakeCreator([.success(.folderNotAllowed)])
        let model = model(.project, creator)
        model.workspaceID = "w1"
        model.chooseFolder("/home/demo/notes")

        #expect(await model.submit() == nil)

        #expect(await creator.requests.first?.item == .project(.init(
            location: .folder(path: "/home/demo/notes"), workspace: nil, agent: "helper", openMode: .chat)))
        #expect(model.failure?.descriptor.code == "folderNotAllowed")
    }

    @Test("第一則訊息沒送到:帶回去放進輸入框")
    func firstMessageNotDelivered() async {
        let model = model(.project, FakeCreator([.success(.created(paneID: "nimbus:1", firstMessageDelivered: false))]))
        model.message = "  Water the beds.  "

        #expect(await model.submit() == .init(paneID: "nimbus:1", unsentMessage: "Water the beds."))
    }

    @Test("各種拒絕各有說明", arguments: [
        (CreationResult.nameTaken, "nameTaken"), (.invalidName, "invalidName"), (.featureDisabled, "featureDisabled"),
        (.agentNotInstalled, "agentNotInstalled"), (.unknown, "unknown"),
    ])
    func rejections(_ result: CreationResult, _ code: String) async {
        let creator = FakeCreator([.success(result)])
        let model = model(.bot, creator)
        model.name = "Keeper"

        #expect(await model.submit() == nil)

        #expect(model.failure?.descriptor.code == code)
        #expect(model.failure?.text.isEmpty == false)
        #expect(await creator.requests.count == 1)
    }

    @Test("連線前就失敗:說沒有建立,不說「不確定」;再送沿用識別碼")
    func notSent() async {
        let creator = FakeCreator(notSent: .unreachable)
        let model = model(.bot, creator)
        model.name = "Keeper"

        _ = await model.submit()
        #expect(model.failure?.descriptor.code == "notSent")
        _ = await model.submit()

        #expect(await creator.requests.map(\.requestID) == ["id-1", "id-1"])
    }

    @Test("來源斷線再回來:輸入的內容都留著,斷線時不能送")
    func keepsInputAcrossReconnect() {
        let model = model(.project, FakeCreator())
        model.workspaceID = "w1"
        model.message = "Water the beds."
        model.openMode = .terminal
        model.model = "big"
        model.effort = "low"

        model.update(nil)
        #expect(!model.canSubmit)
        #expect(model.unavailableReason != nil)
        #expect(model.message == "Water the beds.")
        model.update(source(offers: [.init(kind: "project", unavailable: .featureDisabled)]))
        #expect(!model.canSubmit)
        model.update(source())

        #expect(model.unavailableReason == nil)
        #expect(model.canSubmit)
        #expect(model.message == "Water the beds.")
        #expect(model.workspaceID == "w1")
        #expect(model.openMode == .terminal)
        #expect(model.model == "big")
        #expect(model.effort == "low")
    }

    @Test("重讀後選過的項目不在了:只清掉那一項")
    func updateDropsMissingSelections() {
        let model = model(.botGroup, FakeCreator())
        model.name = "Crew"
        model.toggleMember("b1")
        model.toggleMember("b2")

        model.update(source(bots: [.init(id: "b2", name: "Bot 2")]))

        #expect(model.name == "Crew")
        #expect(model.members == ["b2"])
    }

    @Test("結果不明:不自動重試;使用者再送同樣內容沿用識別碼,改了內容換新的")
    func resendKeepsID() async {
        let creator = FakeCreator([.success(.unknown), .failure(.unreachable), .success(.nameTaken), .success(.nameTaken)])
        let model = model(.bot, creator)
        model.name = "Keeper"

        _ = await model.submit()
        _ = await model.submit()
        #expect(model.failure?.descriptor.code == "unknown")
        _ = await model.submit()
        _ = await model.submit()

        #expect(await creator.requests.map(\.requestID) == ["id-1", "id-1", "id-1", "id-2"])
    }

    @Test("結果不明後改了內容:換新的識別碼")
    func changedContentUsesNewID() async {
        let creator = FakeCreator([.success(.unknown), .success(.unknown)])
        let model = model(.bot, creator)
        model.name = "Keeper"
        _ = await model.submit()
        model.name = "Keeper Two"
        _ = await model.submit()

        #expect(await creator.requests.map(\.requestID) == ["id-1", "id-2"])
    }

    @Test("工作區建好但 Agent 沒啟動:再試沿用那個工作區,不另建一個")
    func reusesCreatedWorkspace() async {
        let garden = CreationProject(id: "p1", name: "garden")
        let creator = FakeCreator([
            .success(.agentNotStarted(project: garden, workspace: .init(id: "w9", name: "garden-9"))),
            .success(.created(paneID: "nimbus:1", firstMessageDelivered: true)),
        ])
        let model = model(.project, creator)

        #expect(await model.submit() == nil)
        #expect(model.selectedProject?.workspaces.map(\.id) == ["w1", "w9"])
        _ = await model.submit()

        guard case .project(let retry)? = await creator.requests.last?.item else { Issue.record("沒有重送"); return }
        #expect(retry.workspace == .existing(id: "w9"))
    }

    @Test("Bot 群組要名稱與 1 到 32 個 Bot")
    func groupLimits() {
        let model = model(.botGroup, FakeCreator())
        model.name = "Crew"
        #expect(!model.canSubmit)
        for bot in model.bots { model.toggleMember(bot.id) }
        #expect(model.members.count == 32)
        #expect(model.isGroupFull)
        #expect(model.canSubmit)
        model.name = " "
        #expect(!model.canSubmit)
    }

    @Test("唯讀裝置不能新增")
    func readOnly() async {
        let creator = FakeCreator()
        let model = model(.project, creator, readOnly: true)
        await model.loadAccess()

        #expect(model.readOnlyReason != nil)
        #expect(!model.canSubmit)
        #expect(await model.submit() == nil)
        #expect(await creator.requests.isEmpty)
    }

    @Test("主機回唯讀:說明原因並停用")
    func hostSaysReadOnly() async {
        let model = model(.project, FakeCreator([.failure(.readOnlyDevice)]))

        #expect(await model.submit() == nil)

        #expect(model.readOnlyReason != nil)
        #expect(!model.canSubmit)
    }
}

/// 依序給出識別碼。
private final class SequenceID: @unchecked Sendable {
    private var count = 0

    var next: @Sendable () -> String {
        { [self] in
            count += 1
            return "id-\(count)"
        }
    }
}

@MainActor
@Suite("加入資料夾時當場新增")
struct SourceFolderCreationTests {
    private struct Folders: NewChatFolderBrowsing {
        let canBrowse = true
        func browsingAvailability() async -> NewChatFolderBrowsingAvailability { .available }
        func list(_ path: String?) async throws -> NewChatFolderListing {
            .init(path: path ?? "/home/demo", folders: path == nil ? ["notes"] : [])
        }
        func resolve(_ path: String) async throws -> String { path }
    }

    private actor Made {
        private(set) var paths: [String] = []
        func add(_ path: String) { paths.append(path) }
    }

    @Test("新增後打開它;同名、含斜線與沒給新增能力時不能新增")
    func createsFolder() async {
        let made = Made()
        let picker = FolderPickerModel(folders: Folders(), start: nil) { await made.add($0) }
        await picker.load()
        #expect(!picker.canCreateFolder(named: "notes"))
        #expect(!picker.canCreateFolder(named: "a/b"))
        #expect(!picker.canCreateFolder(named: "  "))

        #expect(await picker.createFolder(named: "garden"))

        #expect(await made.paths == ["/home/demo/garden"])
        #expect(picker.confirmablePath == "/home/demo/garden")

        let plain = FolderPickerModel(folders: Folders(), start: nil)
        await plain.load()
        #expect(!plain.canCreateFolder(named: "garden"))
    }
}

@MainActor
@Suite("能不能開原本的新聊天")
struct NewItemChatToolTests {
    @Test("狀態不是現在的:照原本的阻擋規則不擋")
    func staleIsNotBlocked() async throws {
        var overview = try #require(
            await HostAgentSourcesTests.loaded(HostAgentSourcesTests.snapshot([], unreadiness: .notInstalled)).overview)
        overview.adesAreKnown = true
        #expect(NewItemPlan.chatToolName(overview) == nil)
        overview.adeReadFailed = true

        #expect(NewItemPlan.chatToolName(overview) != nil)
    }

    @Test("只有 herdr、只有其他來源、兩者都有、都沒有", arguments: [
        (nil, false, "herdr"), (HerdrUnreadiness.notInstalled, true, nil), (nil, true, "herdr"), (.notInstalled, false, nil),
    ] as [(HerdrUnreadiness?, Bool, String?)])
    func fourScenarios(_ unreadiness: HerdrUnreadiness?, _ hasSource: Bool, _ expected: String?) async {
        let sources = hasSource ? [HostAgentSourcesTests.source(.available)] : []
        var overview = await HostAgentSourcesTests.loaded(HostAgentSourcesTests.snapshot(sources, unreadiness: unreadiness)).overview
        overview?.adesAreKnown = true

        #expect(NewItemPlan.chatToolName(overview) == expected)
    }
}

@MainActor
@Suite("新增頁要畫什麼")
struct NewItemRouteTests {
    /// 只有 herdr 的主機:不管帶著什麼進來,都是原本的新增聊天,也沒有「＋」選單。
    @Test("只有 herdr:和原本的新增聊天完全相同", arguments: [
        nil, NewItemChoice.chat, NewItemChoice.source(sourceID: "nimbus", kind: .bot),
    ])
    func herdrOnly(_ choice: NewItemChoice?) async {
        let overview = await HostAgentSourcesTests.loaded(HostAgentSourcesTests.snapshot([])).overview
        let plan = NewItemPlan.make(chatToolName: NewItemPlan.chatToolName(overview), catalog: nil)

        #expect(plan == .existing)
        #expect(overview?.sources.isEmpty == true)
        for preselected in [false, true] {
            #expect(NewItemPlan.route(plan, choice: choice, hasPreselection: preselected, isCatalogLoading: false, heldForm: nil) == .chat)
        }
    }

    @Test("開著的表單在清單消失或重讀時留著;換選別種才換掉")
    func heldFormStays() {
        let bot = NewItemChoice.source(sourceID: "nimbus", kind: .bot)

        #expect(NewItemPlan.route(.existing, choice: nil, hasPreselection: false, isCatalogLoading: false, heldForm: bot)
            == .source(sourceID: "nimbus", kind: .bot))
        #expect(NewItemPlan.route(.existing, choice: bot, hasPreselection: false, isCatalogLoading: true, heldForm: bot)
            == .source(sourceID: "nimbus", kind: .bot))
        #expect(NewItemPlan.route(.existing, choice: .chat, hasPreselection: false, isCatalogLoading: false, heldForm: bot) == .chat)
    }

    @Test("清單晚到:已開的新增聊天表單留著,不換成選擇頁")
    func heldChatStays() {
        let sections = [NewItemSection(id: "chat", title: nil, entries: [.init(.chat), .init(.source(sourceID: "nimbus", kind: .bot))])]

        #expect(NewItemPlan.route(.menu(sections), choice: nil, hasPreselection: false, isCatalogLoading: false, heldForm: .chat) == .chat)
        #expect(NewItemPlan.route(.existing, choice: nil, hasPreselection: false, isCatalogLoading: true, heldForm: .chat) == .chat)
    }

    @Test("全部用不了、也不能開聊天:走原本的設定引導")
    func allUnavailableWithoutChat() {
        let catalog = CreationCatalog(sources: [source(offers: [
            .init(kind: "project", unavailable: .agentNotInstalled), .init(kind: "bot", unavailable: .featureDisabled),
        ])])

        #expect(NewItemPlan.make(chatToolName: nil, catalog: catalog) == .existing)
    }

    @Test("多項又沒選過:先問;「在此新增聊天」直接開聊天")
    func chooser() {
        let sections = [NewItemSection(id: "chat", title: nil, entries: [.init(.chat), .init(.source(sourceID: "nimbus", kind: .bot))])]

        #expect(NewItemPlan.route(.menu(sections), choice: nil, hasPreselection: false, isCatalogLoading: false, heldForm: nil)
            == .chooser(sections))
        #expect(NewItemPlan.route(.menu(sections), choice: nil, hasPreselection: true, isCatalogLoading: false, heldForm: nil) == .chat)
    }
}

@MainActor
@Suite("新增資料夾照檔案管理的閘門")
struct SourceFolderGateTests {
    private struct Capability: FileManagementCapabilityReading {
        let result: Result<FileManagementCapability, HostServiceError>
        func fileManagementCapability() async throws -> FileManagementCapability { try result.get() }
    }

    @Test("依序判斷離線、主機能力、開關", arguments: [
        (Result<FileManagementCapability, HostServiceError>.failure(.unreachable), false, FileManagementGate.State.offline),
        (.success(.needsNewerHostService(installedVersion: "1")), false, .needsNewerHostService(installedVersion: "1")),
        (.success(.available), false, .switchedOff),
        (.success(.available), true, .available),
    ])
    func order(_ result: Result<FileManagementCapability, HostServiceError>, _ isOn: Bool, _ expected: FileManagementGate.State) async {
        let model = SourceCreationModel(
            kind: .project, source: source(), creator: FakeCreator(), isReadOnlyDevice: { false },
            folderGate: FileManagementGate(reader: Capability(result: result), isSwitchedOn: { isOn }))

        await model.loadAccess()

        #expect(model.folderCreationState == expected)
    }
}

@MainActor
@Suite("結果不明後離開再回來")
struct CreationFormsTests {
    private func form(_ forms: CreationForms, _ creator: FakeCreator) -> SourceCreationModel? {
        forms.model(kind: .bot, source: source()) {
            SourceCreationModel(kind: .bot, source: source(), creator: creator, isReadOnlyDevice: { false })
        }
    }

    @Test("結果不明:同一份輸入與識別碼;有結果後換新的表單")
    func keepsUnresolved() async {
        let creator = FakeCreator([.success(.unknown), .success(.created(paneID: "nimbus:1", firstMessageDelivered: true))])
        let forms = CreationForms()
        let first = form(forms, creator)
        first?.name = "Keeper"
        _ = await first?.submit()

        let again = form(forms, creator)
        #expect(again?.name == "Keeper")
        _ = await again?.submit()

        let ids = await creator.requests.map(\.requestID)
        #expect(ids.count == 2 && Set(ids).count == 1)
        #expect(form(forms, creator)?.name == "")
    }
}

