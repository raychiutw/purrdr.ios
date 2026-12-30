import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 回指定的清單與選項,記下送出的建立請求、依序回指定的結果。
private actor FakeCreator: SourceCreating {
    private var replies: [Result<CreationResult, HostServiceError>]
    private(set) var requests: [CreationRequest] = []
    private(set) var queries: [CreationOptionsQuery] = []
    private(set) var addedPaths: [String] = []

    private let notSent: HostServiceError?
    private let notSentCalls: Set<Int>
    private var projects: [CreationProject]
    private var options: CreationOptions
    private var addition: CreationProjectAddition
    private var listFailure: HostServiceError?

    init(
        _ replies: [Result<CreationResult, HostServiceError>] = [], notSent: HostServiceError? = nil, notSentCalls: Set<Int> = [],
        projects: [CreationProject] = [garden], options: CreationOptions = helperOptions,
        addition: CreationProjectAddition = .added(projectID: "p1"), listFailure: HostServiceError? = nil
    ) {
        self.replies = replies
        self.notSent = notSent
        self.notSentCalls = notSentCalls
        self.projects = projects
        self.options = options
        self.addition = addition
        self.listFailure = listFailure
    }

    func set(projects: [CreationProject]? = nil, options: CreationOptions? = nil, listFailure: HostServiceError?? = nil) {
        if let projects { self.projects = projects }
        if let options { self.options = options }
        if let listFailure { self.listFailure = listFailure }
    }

    func creationCatalog() async throws -> CreationCatalog? { nil }

    func creationProjects(sourceID: String) async throws -> [CreationProject] {
        if let listFailure { throw listFailure }
        let reply = projects
        if holdsNextList {
            holdsNextList = false
            await withCheckedContinuation { continuation in
                heldList = continuation
                listIsHeld?.resume()
                listIsHeld = nil
            }
        }
        return reply
    }

    private var holdsNextList = false
    private var heldList: CheckedContinuation<Void, Never>?
    private var listIsHeld: CheckedContinuation<Void, Never>?

    /// 下一次讀專案清單:內容照當時的,但等 `releaseList()` 才回。
    func holdNextList() { holdsNextList = true }

    func waitUntilListIsHeld() async {
        if heldList == nil { await withCheckedContinuation { listIsHeld = $0 } }
    }

    func releaseList() {
        heldList?.resume()
        heldList = nil
    }

    private var failingChoices: Set<String> = []
    private var holdsNextOptions = false
    private var heldOptions: CheckedContinuation<HostServiceError?, Never>?
    private var optionsAreHeld: CheckedContinuation<Void, Never>?

    /// 問這幾個 Agent 的模型清單一律失敗。
    func failChoices(_ agents: Set<String>) { failingChoices = agents }

    /// 下一次讀選項:內容照當時的,但等 `releaseOptions()` 才回。
    func holdNextOptions() { holdsNextOptions = true }

    func waitUntilOptionsAreHeld() async {
        if heldOptions == nil { await withCheckedContinuation { optionsAreHeld = $0 } }
    }

    func releaseOptions(failing: HostServiceError? = nil) {
        heldOptions?.resume(returning: failing)
        heldOptions = nil
    }

    func creationOptions(_ query: CreationOptionsQuery) async throws -> CreationOptions {
        if let listFailure { throw listFailure }
        queries.append(query)
        var reply = options
        if query.agent == nil { reply.choices = nil }
        if holdsNextOptions {
            holdsNextOptions = false
            let failure = await withCheckedContinuation { continuation in
                heldOptions = continuation
                optionsAreHeld?.resume()
                optionsAreHeld = nil
            }
            if let failure { throw failure }
        }
        if let agent = query.agent, failingChoices.contains(agent) { throw HostServiceError.unreachable }
        return reply
    }

    func addCreationProject(sourceID: String, path: String) async throws -> CreationProjectAddition {
        addedPaths.append(path)
        return addition
    }

    func create(_ request: CreationRequest) async throws -> CreationResult {
        requests.append(request)
        if let notSent { throw CreationNotSent(notSent) }
        // 第幾次呼叫(從 1 起)沒送出;不消耗回覆。
        if notSentCalls.contains(requests.count) { throw CreationNotSent(.unreachable) }
        guard !replies.isEmpty else { throw HostServiceError.unreachable }
        return try replies.removeFirst().get()
    }
}

private let garden = CreationProject(id: "p1", name: "garden", path: "/srv/garden", workspaces: [.init(id: "w1", name: "main")])

private let helperOptions = CreationOptions(
    agents: [.init(id: "helper", opens: [.chat, .terminal])], defaultAgent: "helper",
    choices: .init(
        models: [.init(value: "big", display: "Big", isDefault: true, defaultEffort: "low", efforts: ["low"], chatEfforts: ["max"])],
        permissionModes: ["ask"]),
    bots: (1...33).map { CreationChoice(id: "b\($0)", name: "Bot \($0)") })

/// 虛構的來源:app 只看回報的能力,不認名稱。
private func source(
    offers: [CreationOffer] = [.init(kind: .project), .init(kind: .bot), .init(kind: .botGroup)]
) -> CreationSource {
    CreationSource(id: "nimbus", name: "Nimbus", offers: offers)
}

private let twoAgents: CreationOptions = {
    var options = helperOptions
    options.agents.append(.init(id: "other", opens: [.chat]))
    return options
}()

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
        let only = source(offers: [.init(kind: .project), .init(kind: .bot, unavailable: .featureDisabled)])
        let plan = NewItemPlan.make(chatToolName: nil, catalog: .init(sources: [only]))

        #expect(plan == .single(project, unavailable: [.init(bot, unavailable: .featureDisabled)]))
        #expect(plan.offers(project))
        #expect(!plan.offers(bot))
        #expect(!plan.offers(.chat))
    }

}

@MainActor
@Suite("在其他來源新增")
struct SourceCreationModelTests {
    private func model(
        _ kind: CreationKind, _ creator: FakeCreator, readOnly: Bool = false, reload: (@MainActor () async -> CreationSource?)? = nil
    ) async -> SourceCreationModel {
        let model = SourceCreationModel(
            kind: kind, source: source(), creator: creator, isReadOnlyDevice: { readOnly }, makeID: SequenceID().next, reload: reload)
        await model.load()
        return model
    }

    /// 可以送出的專案表單。
    private func project(_ creator: FakeCreator, message: String = "") async -> SourceCreationModel {
        let model = await model(.project, creator)
        model.newWorkspaceName = "beds"
        model.message = message
        return model
    }

    @Test("模型清單讀失敗後換 Agent 讀成功:錯誤收掉,可以送出")
    func choicesFailureClearsOnAnotherAgent() async {
        let creator = FakeCreator(options: twoAgents)
        await creator.failChoices(["helper"])
        let model = await project(creator)
        #expect(model.loadFailure != nil && !model.canSubmit)

        model.agentID = "other"
        #expect(model.loadFailure == nil, "上一個 Agent 的錯誤不再適用")
        await model.loadChoices()

        #expect(model.loadFailure == nil && model.canSubmit)
    }

    @Test("同一題只有一個進行中的請求")
    func oneRequestPerQuestion() async {
        let creator = FakeCreator(options: twoAgents)
        let model = await model(.project, creator)
        model.agentID = "other"
        await creator.holdNextOptions()

        let first = Task.immediate { await model.loadChoices() }
        await creator.waitUntilOptionsAreHeld()
        let second = Task.immediate { await model.loadChoices() }
        await creator.releaseOptions()
        await first.value
        await second.value

        #expect(await creator.queries.filter { $0.agent == "other" }.count == 1)
    }

    @Test("重讀重疊:較早發出的後到不套用,全部讀完才收掉讀取中", arguments: [nil, HostServiceError.unreachable])
    func overlappingLoads(_ olderFailure: HostServiceError?) async {
        let creator = FakeCreator()
        let model = await model(.project, creator)
        await creator.holdNextOptions()
        let slow = Task.immediate { await model.load() }
        await creator.waitUntilOptionsAreHeld()
        await creator.set(options: twoAgents)

        await model.load()
        #expect(model.isLoading, "較早的那次還沒回來")
        await creator.releaseOptions(failing: olderFailure)
        await slow.value

        #expect(model.agents == twoAgents.agents)
        #expect(model.loadFailure == nil)
        #expect(!model.isLoading)
    }

    @Test("讀完清單:預選第一個專案、建議的 Agent、聊天;新工作區要名稱才能送出")
    func defaults() async {
        let creator = FakeCreator([.success(.created(paneID: "nimbus:1"))])
        let model = await model(.project, creator)
        #expect(model.projectID == "p1" && model.agentID == "helper" && model.opening == .chat && model.workspaceID == nil)
        #expect(!model.canSubmit)
        model.newWorkspaceName = "  beds "
        #expect(model.canSubmit)

        #expect(await model.submit() == .init(paneID: "nimbus:1", unsentMessage: nil))

        #expect(await creator.requests == [.init(requestID: "id-1", sourceID: "nimbus", item: .project(.init(
            projectID: "p1", workspace: .new(name: "beds"), agent: "helper")))])
    }

    @Test("專案不能開新工作區:預選現有的;一個都沒有就不能送")
    func cannotAddWorkspace() async {
        var folder = garden
        folder.canAddWorkspace = false
        let model = await model(.project, FakeCreator(projects: [folder]))
        #expect(model.workspaceID == "w1" && model.canSubmit)

        folder.workspaces = []
        let empty = await self.model(.project, FakeCreator(projects: [folder]))
        empty.newWorkspaceName = "beds"
        #expect(!empty.canSubmit)
    }

    @Test("模型清單依 Agent 與工作區分次問;換 Agent 清掉選過的模型")
    func asksPerAgentAndWorkspace() async {
        let creator = FakeCreator()
        let model = await model(.project, creator)
        model.workspaceID = "w1"
        await model.loadChoices()

        #expect(await creator.queries == [
            .init(sourceID: "nimbus", kind: .project),
            .init(sourceID: "nimbus", kind: .project, agent: "helper"),
            .init(sourceID: "nimbus", kind: .project, agent: "helper", workspaceID: "w1"),
        ])
        model.model = "big"
        model.agentID = "other"
        #expect(model.model == nil && model.modelChoices.isEmpty)
    }

    @Test("聊天畫面另外能選的推理強度,改用命令列就拿掉")
    func chatOnlyEfforts() async {
        let model = await model(.project, FakeCreator())
        model.effort = "max"
        #expect(model.effortChoices.map(\.value) == ["low", "max"])

        model.opening = .terminal

        #expect(model.effortChoices.map(\.value) == ["low"])
        #expect(model.effort == nil)
    }

    @Test("模型不能用的權限模式不可選,換到那個模型就清掉;沒選模型看預設模型")
    func unavailablePermissionModes() async {
        var options = helperOptions
        options.choices = .init(
            models: [
                .init(value: "big", display: "Big", isDefault: true, unavailablePermissionModes: ["auto"]),
                .init(value: "small", display: "Small", unavailablePermissionModes: ["plan"]),
            ],
            permissionModes: ["auto", "plan"])
        let creator = FakeCreator([.success(.created(paneID: "nimbus:1"))], options: options)
        let model = await model(.bot, creator)
        model.name = "Keeper"
        model.permissionMode = "auto"
        #expect(model.isPermissionModeUnavailable("auto"))
        #expect(model.permissionMode == nil)
        model.permissionMode = "plan"
        #expect(model.permissionMode == "plan")

        model.model = "small"

        #expect(model.permissionMode == nil)
    }

    @Test("加入資料夾:加成專案後選它,可以挑它的工作區")
    func addsFolder() async {
        let notes = CreationProject(id: "p2", name: "notes", path: "/srv/notes", workspaces: [.init(id: "w2", name: "main")])
        let creator = FakeCreator(addition: .added(projectID: "p2"))
        let model = await model(.project, creator)
        await creator.set(projects: [garden, notes])

        await model.addFolder("/srv/notes")

        #expect(await creator.addedPaths == ["/srv/notes"])
        #expect(model.projectID == "p2" && model.addedFolder == "/srv/notes" && model.failure == nil)
        #expect(model.selectedProject?.workspaces.map(\.id) == ["w2"])
    }

    @Test("加入資料夾之前發出、之後才回來的舊清單:不換掉剛加入的專案")
    func lateListKeepsTheAddedFolder() async {
        let notes = CreationProject(id: "p2", name: "notes", path: "/srv/notes", workspaces: [.init(id: "w2", name: "main")])
        let creator = FakeCreator(addition: .added(projectID: "p2"))
        let model = await model(.project, creator)
        await creator.holdNextList()
        let reload = Task { await model.load() }
        await creator.waitUntilListIsHeld()
        await creator.set(projects: [garden, notes])
        await model.addFolder("/srv/notes")

        await creator.releaseList()
        await reload.value

        #expect(model.projectID == "p2" && model.addedFolder == "/srv/notes")
        #expect(model.projects.map(\.id) == ["p1", "p2"])
    }

    @Test("加不進去:說明原因,原本選的不變", arguments: [
        (CreationProjectAddition.refused(.folderNotAllowed), "folderNotAllowed"),
        (.refused(.folderNotFound), "folderNotFound"), (.unconfirmed, "folderNotAdded"),
    ])
    func folderNotAdded(_ addition: CreationProjectAddition, _ code: String) async {
        let model = await model(.project, FakeCreator(addition: addition))

        await model.addFolder("/srv/notes")

        #expect(model.failure?.descriptor.code == code)
        #expect(model.projectID == "p1" && model.addedFolder == nil)
    }

    @Test("清單讀不到:說明並可再讀")
    func loadFails() async {
        let creator = FakeCreator(listFailure: .unreachable)
        let model = await model(.project, creator)
        #expect(model.loadFailure != nil && !model.canSubmit)

        await creator.set(listFailure: .some(nil))
        await model.load()

        #expect(model.loadFailure == nil && model.projectID == "p1")
    }

    @Test("第一則訊息沒送到:帶回去放進輸入框")
    func firstMessageNotDelivered() async {
        let model = await project(
            FakeCreator([.success(.created(paneID: "nimbus:1", firstMessage: .notDelivered))]), message: "  Water the beds.  ")

        #expect(await model.submit() == .init(paneID: "nimbus:1", unsentMessage: "Water the beds."))
    }

    @Test("命令列沒送到、或不知道有沒有送到:留在表單上顯示,開啟時不寫進草稿", arguments: [
        (CreationFirstMessage.notDelivered, CreationOpening.terminal, SourceCreationModel.Notice.Problem.messageNotSent),
        (.unknown, .chat, .messageUnknown), (.unknown, .terminal, .messageUnknown),
    ])
    func keptOnForm(_ delivery: CreationFirstMessage, _ opening: CreationOpening, _ problem: SourceCreationModel.Notice.Problem) async {
        let model = await project(
            FakeCreator([.success(.created(paneID: "nimbus:1", firstMessage: delivery))]), message: "Water the beds.")
        model.opening = opening

        #expect(await model.submit() == nil)

        #expect(model.notice == .init(problem: problem, paneID: "nimbus:1", message: "Water the beds."))
        #expect(!model.canSubmit)
        #expect(model.openNotice() == .init(paneID: "nimbus:1", unsentMessage: nil))
    }

    @Test("建好了但沒有對話可開:說明,不打開任何聊天", arguments: [
        (CreationResult.created(paneID: nil), SourceCreationModel.Notice.Problem.appearsLater, String?.none),
        (.created(paneID: nil, chatNotOpened: true), .chatNotOpened, nil),
        (.created(paneID: nil, firstMessage: .delivered), .appearsLater, nil),
        (.created(paneID: nil, firstMessage: .notDelivered), .messageNotSent, "Water."),
        (.created(paneID: nil, firstMessage: .unknown), .messageUnknown, "Water."),
    ])
    func createdWithoutChat(_ result: CreationResult, _ problem: SourceCreationModel.Notice.Problem, _ message: String?) async {
        let model = await project(FakeCreator([.success(result)]), message: "Water.")

        #expect(await model.submit() == nil)

        #expect(model.notice == .init(problem: problem, paneID: nil, message: message))
        #expect(model.openNotice() == nil)
        #expect(!model.holdsNotice)
    }

    @Test("每種拒絕各有說明", arguments: CreationRefusal.allCases)
    func refusals(_ reason: CreationRefusal) async {
        let creator = FakeCreator([.success(.refused(reason))])
        let model = await model(.bot, creator)
        model.name = "Keeper"

        #expect(await model.submit() == nil)

        #expect(model.failure?.descriptor.code == reason.rawValue)
        #expect(model.failure?.text.isEmpty == false)
        #expect(await creator.requests.count == 1)
    }

    @Test("主機的狀況變了:重讀能新增什麼", arguments: [CreationRefusal.turnedOff, .agentNotInstalled])
    func reloadsAfterRefusal(_ reason: CreationRefusal) async {
        let off = source(offers: [.init(kind: .bot, unavailable: .featureDisabled)])
        let model = await model(.bot, FakeCreator([.success(.refused(reason))]), reload: { off })
        model.name = "Keeper"

        _ = await model.submit()

        #expect(model.unavailableReason != nil)
        #expect(!model.canSubmit)
    }

    @Test("連線前就失敗:說沒有建立,不說「不確定」;沒有要沿用的識別碼")
    func notSent() async {
        let creator = FakeCreator(notSent: .unreachable)
        let model = await model(.bot, creator)
        model.name = "Keeper"

        _ = await model.submit()
        #expect(model.failure?.descriptor.code == "notSent")
        _ = await model.submit()

        #expect(await creator.requests.map(\.requestID) == ["id-1", "id-2"])
    }

    @Test("送出後沒回覆:不知道;不自動重試;再送同樣內容沿用識別碼")
    func noReplyKeepsID() async {
        let creator = FakeCreator([.failure(.connectionLost), .failure(.unreachable)])
        let model = await model(.bot, creator)
        model.name = "Keeper"

        _ = await model.submit()
        #expect(model.failure?.descriptor.code == "unknown")
        #expect(await creator.requests.count == 1)
        _ = await model.submit()

        #expect(await creator.requests.map(\.requestID) == ["id-1", "id-1"])
        #expect(model.mayAlreadyBeCreated)
    }

    @Test("主機回「不知道結果」:使用者看過後再按,才換新的識別碼;仍記得可能已建立")
    func unconfirmedThenRetry() async {
        let creator = FakeCreator([.success(.unconfirmed), .success(.refused(.nameTaken))])
        let model = await model(.bot, creator)
        model.name = "Keeper"

        _ = await model.submit()
        #expect(model.failure?.descriptor.code == "unknown")
        #expect(await creator.requests.count == 1)
        _ = await model.submit()

        #expect(await creator.requests.map(\.requestID) == ["id-1", "id-2"])
        #expect(model.mayAlreadyBeCreated)
    }

    @Test("沒回覆後改了內容:換新的識別碼")
    func changedContentUsesNewID() async {
        let creator = FakeCreator([.failure(.connectionLost), .failure(.connectionLost)])
        let model = await model(.bot, creator)
        model.name = "Keeper"
        _ = await model.submit()
        model.name = "Keeper Two"
        _ = await model.submit()

        #expect(await creator.requests.map(\.requestID) == ["id-1", "id-2"])
    }

    @Test("工作區建好但 Agent 沒啟動:再試沿用那個工作區,不另建一個")
    func reusesCreatedWorkspace() async {
        let creator = FakeCreator([
            .success(.workspaceOnly(workspaceID: "w9", reason: .refused)), .success(.created(paneID: "nimbus:1")),
        ])
        let model = await project(creator)

        #expect(await model.submit() == nil)
        #expect(model.failure?.descriptor.code == "agentNotStarted")
        #expect(model.workspaceID == "w9")
        #expect(model.selectedProject?.workspaces.map(\.name) == ["main", "beds"])
        _ = await model.submit()

        guard case .project(let retry)? = await creator.requests.last?.item else { Issue.record("沒有重送"); return }
        #expect(retry.workspace == .existing(id: "w9"))
        #expect(await creator.requests.map(\.requestID) == ["id-1", "id-2"])
    }

    @Test("接手建好的工作區後改選別的,清單重讀不蓋回")
    func adoptedOnlyOnce() async {
        let creator = FakeCreator([.success(.workspaceOnly(workspaceID: "w9", reason: .refused))])
        let model = await project(creator)
        _ = await model.submit()

        model.workspaceID = "w1"
        await model.load()

        #expect(model.workspaceID == "w1")
        #expect(model.selectedProject?.workspaces.map(\.id) == ["w1", "w9"])
    }

    @Test("Bot 群組要名稱與 1 到 32 個 Bot")
    func groupLimits() async {
        let model = await model(.botGroup, FakeCreator())
        model.name = "Crew"
        #expect(!model.canSubmit)
        for bot in model.bots { model.toggleMember(bot.id) }
        #expect(model.members.count == 32)
        #expect(model.isGroupFull)
        #expect(model.canSubmit)
        model.name = " "
        #expect(!model.canSubmit)
    }

    @Test("來源斷線再回來:輸入的內容都留著,斷線時不能送")
    func keepsInputAcrossReconnect() async {
        let model = await project(FakeCreator(), message: "Water the beds.")
        model.workspaceID = "w1"
        model.opening = .terminal
        model.model = "big"
        model.effort = "low"

        model.update(nil)
        #expect(!model.canSubmit)
        #expect(model.unavailableReason != nil)
        model.update(source(offers: [.init(kind: .project, unavailable: .featureDisabled)]))
        #expect(!model.canSubmit)
        model.update(source())
        await model.load()

        #expect(model.unavailableReason == nil)
        #expect(model.canSubmit)
        #expect(model.message == "Water the beds.")
        #expect(model.workspaceID == "w1")
        #expect(model.opening == .terminal)
        #expect(model.model == "big")
        #expect(model.effort == "low")
    }

    @Test("重讀後選過的項目不在了:只清掉那一項")
    func reloadDropsMissingSelections() async {
        let creator = FakeCreator()
        let model = await model(.botGroup, creator)
        model.name = "Crew"
        model.toggleMember("b1")
        model.toggleMember("b2")
        await creator.set(options: .init(bots: [.init(id: "b2", name: "Bot 2")]))

        await model.load()

        #expect(model.name == "Crew")
        #expect(model.members == ["b2"])
    }

    @Test("唯讀裝置不能新增")
    func readOnly() async {
        let creator = FakeCreator()
        let model = await model(.project, creator, readOnly: true)
        model.newWorkspaceName = "beds"

        #expect(model.readOnlyReason != nil)
        #expect(!model.canSubmit)
        #expect(await model.submit() == nil)
        #expect(await creator.requests.isEmpty)
    }

    @Test("主機回唯讀:說明原因並停用")
    func hostSaysReadOnly() async {
        let model = await project(FakeCreator([.failure(.readOnlyDevice)]))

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
            .init(kind: .project, unavailable: .outdated), .init(kind: .bot, unavailable: .featureDisabled),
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

        await model.load()

        #expect(model.folderCreationState == expected)
    }
}

@MainActor
@Suite("結果不明後離開再回來")
struct CreationFormsTests {
    private func form(_ forms: CreationForms, _ creator: FakeCreator, kind: CreationKind = .bot) async -> SourceCreationModel? {
        let model = forms.model(kind: kind, source: source()) {
            SourceCreationModel(kind: kind, source: source(), creator: creator, isReadOnlyDevice: { false })
        }
        await model?.load()
        return model
    }

    @Test("建好但第一則訊息沒送到(命令列):離開再回來還看得到那則訊息;開過聊天後換新的表單")
    func keepsUndeliveredMessage() async {
        let creator = FakeCreator([.success(.created(paneID: "nimbus:1", firstMessage: .notDelivered))])
        let forms = CreationForms()
        let first = await form(forms, creator, kind: .project)
        first?.newWorkspaceName = "beds"
        first?.opening = .terminal
        first?.message = "澆水"
        _ = await first?.submit()

        #expect(await form(forms, creator, kind: .project)?.notice?.message == "澆水")

        _ = await form(forms, creator, kind: .project)?.openNotice()
        #expect(await form(forms, creator, kind: .project)?.notice == nil)
    }

    @Test("沒回覆:同一份輸入與識別碼;有結果後換新的表單")
    func keepsUnresolved() async {
        let creator = FakeCreator([.failure(.connectionLost), .success(.created(paneID: "nimbus:1"))])
        let forms = CreationForms()
        let first = await form(forms, creator)
        first?.name = "Keeper"
        _ = await first?.submit()

        let again = await form(forms, creator)
        #expect(again?.name == "Keeper")
        _ = await again?.submit()

        let ids = await creator.requests.map(\.requestID)
        #expect(ids.count == 2 && Set(ids).count == 1)
        #expect(await form(forms, creator)?.name == "")
    }
}

@MainActor
private final class Current {
    var creator: FakeCreator
    init(_ creator: FakeCreator) { self.creator = creator }
}

@MainActor
@Suite("結果不明的請求一直留著,直到主機明確回覆")
struct CreationPendingTests {
    private func make(_ forms: CreationForms, _ creator: FakeCreator, kind: CreationKind = .bot) async -> SourceCreationModel? {
        let model = forms.model(kind: kind, source: source()) {
            SourceCreationModel(kind: kind, source: source(), creator: creator, isReadOnlyDevice: { false })
        }
        await model?.load()
        return model
    }

    @Test("重試沒送出:仍留著,識別碼不變")
    func notSentAfterNoReply() async {
        let creator = FakeCreator([.failure(.connectionLost), .failure(.connectionLost)], notSentCalls: [2])
        let forms = CreationForms()
        let first = await make(forms, creator)
        first?.name = "Keeper"
        _ = await first?.submit()
        _ = await first?.submit()

        let again = await make(forms, creator)
        #expect(again?.name == "Keeper")
        _ = await again?.submit()

        let ids = await creator.requests.map(\.requestID)
        #expect(ids.count == 3 && Set(ids).count == 1)
    }

    @Test("改了內容再改回來:沿用原本的識別碼")
    func backToOriginal() async {
        let creator = FakeCreator([.failure(.connectionLost), .failure(.connectionLost), .failure(.connectionLost)])
        let form = await make(CreationForms(), creator)
        for name in ["Keeper", "Other", "Keeper"] {
            form?.name = name
            _ = await form?.submit()
        }

        let ids = await creator.requests.map(\.requestID)
        #expect(ids.first == ids.last)
        #expect(Set(ids).count == 2)
    }

    @Test("第一次就沒送到:沒有要留的")
    func neverSent() async {
        let creator = FakeCreator(notSent: .unreachable)
        let forms = CreationForms()
        let first = await make(forms, creator)
        first?.name = "Keeper"
        _ = await first?.submit()

        #expect(first?.mayAlreadyBeCreated == false)
        #expect(await make(forms, creator)?.name == "")
    }

    @Test("另一份內容建好了,原本不明的還在:表單清空,不會再建一次剛建好的")
    func createdClearsInput() async {
        let creator = FakeCreator([.failure(.connectionLost), .success(.created(paneID: "nimbus:1"))])
        let forms = CreationForms()
        let first = await make(forms, creator)
        first?.name = "Keeper"
        _ = await first?.submit()
        first?.name = "Other"
        _ = await first?.submit()

        #expect(await make(forms, creator)?.name == "")
    }

    @Test("按捨棄:內容丟掉,下次是新的表單")
    func discard() async {
        let creator = FakeCreator([.success(.unconfirmed)])
        let forms = CreationForms()
        let first = await make(forms, creator)
        first?.name = "Keeper"
        _ = await first?.submit()
        #expect(first?.mayAlreadyBeCreated == true)

        if let first { forms.discard(first) }

        #expect(await make(forms, creator)?.name == "")
    }

    @Test("成員重建後,留著的表單用新的連線、同一個識別碼")
    func usesCurrentConnections() async {
        let old = FakeCreator([.failure(.connectionLost)])
        let new = FakeCreator([.failure(.connectionLost)])
        let current = Current(old)
        let form = SourceCreationModel(
            kind: .bot, source: source(), connect: { .init(creator: current.creator, isReadOnlyDevice: { false }) }, makeID: SequenceID().next)
        await form.load()
        form.name = "Keeper"
        _ = await form.submit()

        current.creator = new
        _ = await form.submit()

        let first = await old.requests.map(\.requestID)
        let second = await new.requests.map(\.requestID)
        #expect(second.count == 1 && first == second)
    }
}

@MainActor
@Suite("新增表單由 HostsModel 依主機保存")
struct CreationFormsStoreTests {
    @Test("成員重建後仍是同一份;刪除主機、結束 Demo 就清掉")
    func keptByHost() async throws {
        let model = DemoModeTests.model(saved: [DemoModeTests.studio])
        let host = HostSelection.host(DemoModeTests.studio.id)

        let forms = model.creationForms(for: host)
        var moved = DemoModeTests.studio
        moved.connection = HostsModelTests.httpsStudio.connection
        // 換連線方式:成員丟掉重建。
        try await model.applySynced(HostSyncOutcome(saves: [moved]))
        #expect(model.creationForms(for: host) === forms)
        try await model.delete(DemoModeTests.studio.id)
        #expect(model.creationForms(for: host) !== forms)

        model.enterDemoMode()
        let demo = model.creationForms(for: .demo)
        _ = model.exitDemoMode()
        #expect(model.creationForms(for: .demo) !== demo)
    }
}


@Suite("新增表單:權限模式名稱")
struct CreationPermissionNameTests {
    @Test("認得的權限模式用 app 既有的名稱,不認得的照主機給的")
    func names() {
        let ids = ["manual", "acceptEdits", "plan", "careful"]
        let names = ids.map { SourceCreationView.permissionName(of: $0) }

        #expect(names == [String(localized: "Ask Every Time"), String(localized: "Accept Edits"), String(localized: "Plan"), "careful"])
    }
}
