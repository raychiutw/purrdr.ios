import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 在一個對話來源新增專案、Bot 或 Bot 群組的表單(#1712)。清單與選項依專案、Agent、工作區分次向主機問。
@MainActor
@Observable
public final class SourceCreationModel {
    public static let groupLimit = 32

    /// 建好之後要打開的對話。
    public struct Created: Equatable, Sendable {
        public var paneID: String
        /// 第一則訊息沒送到:放回聊天的輸入框。
        public var unsentMessage: String?
    }

    /// 建好了,但有使用者要看過的事:留在表單上,看過前不能再送。
    public struct Notice: Equatable, Sendable {
        public enum Problem: Sendable, Equatable {
            /// 第一則訊息沒送到,而且沒有可以放回的輸入框(命令列或還沒出現)。
            case messageNotSent
            /// 不知道第一則訊息有沒有送到;不寫回輸入框,免得直接重送。
            case messageUnknown
            /// 建好了但還沒出現在清單上。
            case appearsLater
            /// Bot 建好了但聊天沒打開。
            case chatNotOpened
        }

        public var problem: Problem
        /// 可以打開的對話;`nil` 是沒有。
        public var paneID: String?
        /// 可拷貝的第一則訊息。
        public var message: String?
    }

    public let kind: CreationKind
    public let sourceID: String
    public private(set) var sourceName: String
    public private(set) var projects: [CreationProject] = []
    public private(set) var agents: [CreationAgent] = []
    public private(set) var bots: [CreationChoice] = []
    /// 主機現在不能建立這一種(來源斷線、功能被關掉)時的說明;輸入的內容留著。
    public private(set) var unavailableReason: String?

    public var name = ""
    /// 專案:要在哪個專案開。Bot:工作的專案,`nil` 不指定。
    public var projectID: String? {
        didSet {
            guard projectID != oldValue else { return }
            workspaceID = nil
            addedFolder = nil
            normalizeWorkspace()
        }
    }
    /// 沿用的現有工作區;`nil` 開新的。
    public var workspaceID: String?
    public var newWorkspaceName = ""
    public var agentID: String = "" {
        didSet {
            guard agentID != oldValue else { return }
            model = nil
            effort = nil
            permissionMode = nil
            choices = nil
            loadedQuery = nil
            normalizeOpening()
        }
    }
    public var model: String? {
        didSet { if model != oldValue { dropUnusableSelections() } }
    }
    public var effort: String?
    public var permissionMode: String? {
        didSet { if let permissionMode, isPermissionModeUnavailable(permissionMode) { self.permissionMode = nil } }
    }
    public var opening = CreationOpening.chat {
        didSet { if opening != oldValue { dropUnusableSelections() } }
    }
    public var message = ""
    public private(set) var members: [String] = []

    public var isLoading: Bool { loadsInFlight > 0 }
    /// 清單與選項讀到過了:之後重讀不再換回骨架(`reread()` 除外)。
    public private(set) var hasLoaded = false
    private(set) var hasAttemptedLoad = false
    private var loadsInFlight = 0
    public private(set) var isSubmitting = false
    public private(set) var isAddingFolder = false
    public private(set) var readOnlyReason: String?
    public private(set) var failure: DisplayedError?
    /// 清單或選項讀不到。模型清單的錯誤只屬於問的那一題,換 Agent 或工作區就不再適用。
    public var loadFailure: DisplayedError? {
        listFailure ?? (choicesFailure?.query == choicesQuery ? choicesFailure?.error : nil)
    }
    private var listFailure: DisplayedError?
    private var choicesFailure: (query: CreationOptionsQuery, error: DisplayedError)?
    public private(set) var notice: Notice?
    /// 剛加入成專案、而且還選著的資料夾。
    public private(set) var addedFolder: String?
    /// 能不能瀏覽主機資料夾(「加入其他資料夾…」);`load()` 查過才開。
    public private(set) var canBrowseFolders = false
    /// 能不能當場新增資料夾;`load()` 照檔案管理的閘門查(離線、主機能力、開關)。
    public private(set) var folderCreationState: FileManagementGate.State?

    /// 建立要用的連線;主機成員重建後要拿新的,所以每次用時才取。
    public struct Connections {
        var creator: any SourceCreating
        var isReadOnlyDevice: @Sendable () async -> Bool
        var folders: (any NewChatFolderBrowsing)?
        var makeFolder: (@Sendable (String) async throws -> Void)?
        var folderGate: FileManagementGate?
        var reload: (@MainActor () async -> CreationSource?)?

        public init(
            creator: any SourceCreating, isReadOnlyDevice: @escaping @Sendable () async -> Bool,
            folders: (any NewChatFolderBrowsing)? = nil, makeFolder: (@Sendable (String) async throws -> Void)? = nil,
            folderGate: FileManagementGate? = nil, reload: (@MainActor () async -> CreationSource?)? = nil
        ) {
            self.creator = creator
            self.isReadOnlyDevice = isReadOnlyDevice
            self.folders = folders
            self.makeFolder = makeFolder
            self.folderGate = folderGate
            self.reload = reload
        }
    }

    private var defaultAgent: String?
    private var choices: CreationAgentChoices?
    /// `choices` 是問哪一題得到的;同一題不重問。
    private var loadedQuery: CreationOptionsQuery?
    /// 主機建好了、但 Agent 沒啟動的工作區:清單重讀後仍要列得到。
    private var adopted: (projectID: String, workspace: CreationChoice)?
    private let connect: @MainActor () -> Connections
    private let makeID: @Sendable () -> String
    /// 送出過、沒收到主機回覆的請求。內容一樣就沿用識別碼,重送不會建立兩份;改了又改回來也一樣。
    private var pending: [(item: CreationRequest.Item, id: String)] = []
    /// 主機回過「不知道結果」:下次按是使用者看過後的重試(新的識別碼),但仍可能已經建立。
    private var wasUnconfirmed = false
    private var isNoticeOpened = false
    /// 使用者按了「捨棄」:還在路上的回覆不再打開對話。
    private var isDiscarded = false

    /// 有結果不明的請求(含正在送出的):可能已經建立。離開再回來要留著這一份(`CreationForms`)。
    public var mayAlreadyBeCreated: Bool { !pending.isEmpty || wasUnconfirmed }
    /// 有使用者還沒看過就離開的結果:同樣留著這一份。
    public var holdsNotice: Bool { notice != nil && !isNoticeOpened }

    public func discard() {
        isDiscarded = true
        wasUnconfirmed = false
        clearInput()
    }

    public convenience init(
        kind: CreationKind, source: CreationSource, creator: any SourceCreating,
        isReadOnlyDevice: @escaping @Sendable () async -> Bool,
        makeID: @escaping @Sendable () -> String = { UUID().uuidString },
        folders: (any NewChatFolderBrowsing)? = nil, makeFolder: (@Sendable (String) async throws -> Void)? = nil,
        folderGate: FileManagementGate? = nil, reload: (@MainActor () async -> CreationSource?)? = nil
    ) {
        let connections = Connections(
            creator: creator, isReadOnlyDevice: isReadOnlyDevice, folders: folders, makeFolder: makeFolder, folderGate: folderGate,
            reload: reload)
        self.init(kind: kind, source: source, connect: { connections }, makeID: makeID)
    }

    public init(
        kind: CreationKind, source: CreationSource, connect: @escaping @MainActor () -> Connections,
        makeID: @escaping @Sendable () -> String = { UUID().uuidString }
    ) {
        self.connect = connect
        self.makeID = makeID
        self.kind = kind
        sourceID = source.id
        sourceName = source.name
    }

    // MARK: 讀取

    @ObservationIgnored private var loadOrder = ReadOrder()
    @ObservationIgnored private var projectOrder = ReadOrder()
    /// 目前套用的選項是第幾次重讀的;重讀之後模型清單要重問,之前問的不算。
    @ObservationIgnored private var optionsRead = 0
    private struct ChoicesQuestion: Hashable {
        var query: CreationOptionsQuery
        var optionsRead: Int
    }
    @ObservationIgnored private let choicesRequests = SharedRequests<ChoicesQuestion>()

    public func load() async {
        // 查權限前就算讀取中:`reread()` 之後畫面不能先閃出重試。
        loadsInFlight += 1
        defer { loadsInFlight -= 1 }
        await loadAccess()
        guard unavailableReason == nil else { return }
        hasAttemptedLoad = true
        listFailure = nil
        choicesFailure = nil
        let read = loadOrder.issue()
        let creator = connect().creator
        do {
            switch kind {
            case .project: try await loadProjects(creator)
            // Bot 的專案可以不指定:讀不到就不列。
            case .bot: try? await loadProjects(creator)
            case .botGroup: break
            }
            let options = try await creator.creationOptions(.init(sourceID: sourceID, kind: kind))
            guard loadOrder.accept(read) else { return }
            optionsRead = read
            apply(options)
            loadedQuery = nil
            await loadChoices()
            hasLoaded = true
        } catch {
            if loadOrder.accept(read), let failure = loadError(error) { listFailure = failure }
        }
    }

    /// 斷線重連後、或讀取失敗後整張重讀:換回骨架。輸入的內容留著。
    public func reread() async {
        hasLoaded = false
        await load()
    }

    /// 讀不到或主機不能用時的重試:先重讀能新增什麼。
    public func retry() async {
        loadsInFlight += 1
        defer { loadsInFlight -= 1 }
        listFailure = nil
        choicesFailure = nil
        if let reload = connect().reload { update(await reload()) }
        await load()
    }

    /// 要列模型與權限模式得問的那一題;換 Agent 或工作區就不一樣。
    public var choicesQuery: CreationOptionsQuery? {
        guard kind != .botGroup, !agentID.isEmpty else { return nil }
        return .init(sourceID: sourceID, kind: kind, agent: agentID, workspaceID: kind == .project ? workspaceID : nil)
    }

    public func loadChoices() async {
        guard let query = choicesQuery, query != loadedQuery else { return }
        let question = ChoicesQuestion(query: query, optionsRead: optionsRead)
        await choicesRequests.run(question) { await self.readChoices(question) }
    }

    private func readChoices(_ question: ChoicesQuestion) async {
        let query = question.query
        if choicesFailure?.query == query { choicesFailure = nil }
        /// 期間換了 Agent、工作區或重讀過:這份不是現在要的。
        var isCurrent: Bool { query == choicesQuery && question.optionsRead == optionsRead }
        do {
            let reply = try await connect().creator.creationOptions(query)
            guard isCurrent else { return }
            choices = reply.choices
            // 模型清單「這次不知道」的下次再問。
            if choices?.models != nil { loadedQuery = query }
            dropUnusableSelections()
        } catch {
            if isCurrent, let failure = loadError(error) { choicesFailure = (query, failure) }
        }
    }

    private func loadError(_ error: any Error) -> DisplayedError? {
        guard !(error is CancellationError) else { return nil }
        return DisplayedError(HostErrorText.message(for: error), category: "creation", code: "load")
    }

    private func loadAccess() async {
        let connections = connect()
        readOnlyReason = await connections.isReadOnlyDevice() ? HostErrorText.message(for: HostServiceError.readOnlyDevice) : nil
        canBrowseFolders = await connections.folders?.browsingAvailability() == .available
        await connections.folderGate?.refresh()
        folderCreationState = connections.folderGate?.state
    }

    /// 重讀與加入資料夾可能同時在讀:比已套用的更早發出的那一份是舊的,不用。
    private func loadProjects(_ creator: any SourceCreating) async throws {
        let read = projectOrder.issue()
        let loaded = try await creator.creationProjects(sourceID: sourceID)
        guard projectOrder.accept(read) else { return }
        apply(projects: loaded)
    }

    private func apply(projects loaded: [CreationProject]) {
        projects = loaded
        if let adopted, let index = projects.firstIndex(where: { $0.id == adopted.projectID }),
           !projects[index].workspaces.contains(where: { $0.id == adopted.workspace.id }) {
            projects[index].workspaces.append(adopted.workspace)
        }
        if let projectID, !projects.contains(where: { $0.id == projectID }) { self.projectID = nil }
        if kind == .project, projectID == nil { projectID = projects.first?.id }
        normalizeWorkspace()
    }

    private func apply(_ options: CreationOptions) {
        agents = options.agents
        defaultAgent = options.defaultAgent
        bots = options.bots
        members.removeAll { id in !bots.contains { $0.id == id } }
        if !agents.contains(where: { $0.id == agentID }) {
            agentID = agents.first { $0.id == defaultAgent }?.id ?? agents.first?.id ?? ""
        }
        normalizeOpening()
    }

    /// 選的工作區不在了就清掉;專案不能開新工作區時選第一個現有的。
    private func normalizeWorkspace() {
        guard let project = selectedProject else { return workspaceID = nil }
        if let workspaceID, !project.workspaces.contains(where: { $0.id == workspaceID }) { self.workspaceID = nil }
        if workspaceID == nil, !project.canAddWorkspace { workspaceID = project.workspaces.first?.id }
    }

    private func normalizeOpening() {
        guard !openings.isEmpty, !openings.contains(opening) else { return }
        opening = openings.contains(.chat) ? .chat : openings[0]
    }

    private func dropUnusableSelections() {
        guard choices != nil else { return }
        if let model, !modelChoices.contains(where: { $0.value == model }) { self.model = nil }
        if let effort, !effortChoices.contains(where: { $0.value == effort }) { self.effort = nil }
        if let permissionMode, !permissionModes.contains(permissionMode) || isPermissionModeUnavailable(permissionMode) {
            self.permissionMode = nil
        }
    }

    /// 主機能新增的清單變了(重連、重讀)。`nil` 是這個來源現在不在。
    public func update(_ source: CreationSource?) {
        guard let source, source.offers.contains(where: { $0.kind == kind && $0.unavailable == nil }) else {
            unavailableReason = String(localized: "Your host can’t create this right now. What you entered is kept.")
            return
        }
        unavailableReason = nil
        sourceName = source.name
    }

    // MARK: 選項

    public var openings: [CreationOpening] {
        kind == .project ? agents.first { $0.id == agentID }?.opens ?? [] : []
    }

    public var permissionModes: [String] { kind == .bot ? choices?.permissionModes ?? [] : [] }

    public func isPermissionModeUnavailable(_ mode: String) -> Bool {
        choices?.unavailablePermissionModes(model: model).contains(mode) == true
    }

    public var launchChoices: LaunchChoices {
        LaunchChoices(options: choices?.launchOptions(agent: agentID, opening: kind == .project ? opening : .chat), model: model)
    }

    public var modelChoices: [AgentLaunchOptions.Model] { launchChoices.modelChoices }
    public var effortChoices: [AgentLaunchOptions.Effort] { launchChoices.effortChoices }
    public var effortMayBeIgnored: Bool { launchChoices.effortMayBeIgnored }

    /// 選了的專案(可以挑它的工作區)。
    public var selectedProject: CreationProject? {
        projects.first { $0.id == projectID }
    }

    /// 「加入其他資料夾…」選定:請主機加成專案再選它。主機認得已經是專案的資料夾,所以可以安全重做。
    public func addFolder(_ path: String) async {
        guard !isAddingFolder else { return }
        isAddingFolder = true
        defer { isAddingFolder = false }
        failure = nil
        let creator = connect().creator
        let notAdded = String(localized: "Purrdr couldn’t add this folder. Try again.")
        do {
            switch try await creator.addCreationProject(sourceID: sourceID, path: path) {
            case .added(let id):
                try await loadProjects(creator)
                guard projects.contains(where: { $0.id == id }) else { return fail("folderNotAdded", notAdded) }
                projectID = id
                addedFolder = path
            case .refused(let reason):
                fail(reason.rawValue, text(for: reason))
            case .unconfirmed:
                fail("folderNotAdded", notAdded)
            }
        } catch HostServiceError.readOnlyDevice {
            readOnlyReason = HostErrorText.message(for: HostServiceError.readOnlyDevice)
        } catch {
            fail("folderNotAdded", notAdded + " " + HostErrorText.message(for: error))
        }
    }

    /// 「加入其他資料夾…」的資料夾瀏覽;`makeFolder` 有值時可以當場新增資料夾。
    public func makeFolderPicker() -> FolderPickerModel? {
        let connections = connect()
        guard let folders = connections.folders else { return nil }
        let canCreate = readOnlyReason == nil && (connections.folderGate == nil || folderCreationState == .available)
        return FolderPickerModel(folders: folders, start: nil, makeFolder: canCreate ? connections.makeFolder : nil)
    }

    public func toggleMember(_ id: String) {
        if let index = members.firstIndex(of: id) {
            members.remove(at: index)
        } else if members.count < Self.groupLimit {
            members.append(id)
        }
    }

    public var isGroupFull: Bool { members.count >= Self.groupLimit }

    // MARK: 送出

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedMessage: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedWorkspaceName: String { newWorkspaceName.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var hasUnsentInput: Bool {
        !trimmedName.isEmpty || !trimmedMessage.isEmpty || !trimmedWorkspaceName.isEmpty || !members.isEmpty
    }

    var draft: NewItemDraft {
        kind == .project ? NewItemDraft(message: message) : NewItemDraft(name: name)
    }

    func apply(_ draft: NewItemDraft) {
        if kind == .project {
            message = draft.message ?? message
        } else {
            name = draft.name ?? name
        }
    }

    private var item: CreationRequest.Item? {
        let agent = agents.first { $0.id == agentID }?.id
        let sentModel = modelChoices.contains { $0.value == model } ? model : nil
        let sentEffort = effortChoices.contains { $0.value == effort } ? effort : nil
        switch kind {
        case .project:
            guard let project = selectedProject, let agent, openings.contains(opening) else { return nil }
            let workspace: CreationRequest.Workspace
            if let workspaceID {
                workspace = .existing(id: workspaceID)
            } else if project.canAddWorkspace, !trimmedWorkspaceName.isEmpty {
                workspace = .new(name: trimmedWorkspaceName)
            } else {
                return nil
            }
            return .project(.init(
                projectID: project.id, workspace: workspace, agent: agent, opening: opening, model: sentModel, effort: sentEffort,
                firstMessage: trimmedMessage.isEmpty ? nil : trimmedMessage))
        case .bot:
            guard !trimmedName.isEmpty, let agent else { return nil }
            return .bot(.init(
                name: trimmedName, projectID: projectID, agent: agent, model: sentModel, effort: sentEffort,
                permissionMode: permissionMode))
        case .botGroup:
            guard !trimmedName.isEmpty, (1...Self.groupLimit).contains(members.count) else { return nil }
            return .botGroup(.init(name: trimmedName, botIDs: members))
        }
    }

    /// 選好的主機現在能用(新增頁依 `NewItemHostList` 給)。
    var hostAllowsSubmit = true

    public var canSubmit: Bool {
        hostAllowsSubmit && !isSubmitting && !isAddingFolder && !isLoading && notice == nil && readOnlyReason == nil && unavailableReason == nil
            && loadFailure == nil && item != nil
    }

    /// 送出。成功回傳要打開的對話;其他情況原因放在 `failure` 或 `notice`,不自動重試。
    public func submit() async -> Created? {
        guard canSubmit, let item else { return nil }
        let earlier = pending.first { $0.item == item }?.id
        let id = earlier ?? makeID()
        if earlier == nil { pending.append((item, id)) }
        isSubmitting = true
        failure = nil
        defer { isSubmitting = false }
        let connections = connect()
        let result: CreationResult
        do {
            result = try await connections.creator.create(.init(requestID: id, sourceID: sourceID, item: item))
        } catch HostServiceError.readOnlyDevice {
            // 這次沒送到主機;先前送過而結果不明的仍要留著。
            if earlier == nil { settle(id) }
            readOnlyReason = HostErrorText.message(for: HostServiceError.readOnlyDevice)
            return nil
        } catch let notSent as CreationNotSent {
            let reason = HostErrorText.message(for: notSent.cause)
            if earlier == nil {
                settle(id)
                fail("notSent", String(localized: "This wasn’t sent to your host, so nothing was created.") + " " + reason)
            } else {
                fail("unknown", Self.unknownMessage + " " + reason)
            }
            return nil
        } catch {
            // 分不出主機收了沒:照「不知道」處理,留著識別碼。
            fail("unknown", Self.unknownMessage)
            return nil
        }
        // 主機回覆了這個識別碼:再按就是新的一次。
        settle(id)
        if result == .unconfirmed { wasUnconfirmed = true }
        if isDiscarded { return nil }
        switch result {
        case .created(let paneID, let delivery, let chatNotOpened):
            wasUnconfirmed = false
            // 這一份之後還留著(另有結果不明的請求):清掉剛建好的內容,才不會再建一次。
            if mayAlreadyBeCreated { clearInput() }
            return finish(item, paneID: paneID, delivery: delivery, chatNotOpened: chatNotOpened)
        case .workspaceOnly(let workspaceID, let reason):
            adopt(workspaceID, for: item)
            var message = String(localized: "The workspace was created, but the agent didn’t start. Try again to start it there.")
            if reason != .refused { message += " " + text(for: reason) }
            fail("agentNotStarted", message)
        case .refused(let reason):
            fail(reason.rawValue, text(for: reason))
            await reload(after: reason, connections)
        case .unconfirmed:
            fail("unknown", Self.unknownMessage)
        }
        return nil
    }

    private func finish(_ item: CreationRequest.Item, paneID: String?, delivery: CreationFirstMessage?, chatNotOpened: Bool) -> Created? {
        let firstMessage: String? = if case .project(let project) = item { project.firstMessage } else { nil }
        let opening: CreationOpening = if case .project(let project) = item { project.opening } else { .chat }
        let problem: Notice.Problem
        if chatNotOpened {
            problem = .chatNotOpened
        } else if delivery == .unknown {
            problem = .messageUnknown
        } else if delivery == .notDelivered, opening == .terminal || paneID == nil {
            problem = .messageNotSent
        } else if let paneID {
            return Created(paneID: paneID, unsentMessage: delivery == .notDelivered ? firstMessage : nil)
        } else {
            problem = .appearsLater
        }
        let keepsMessage = problem == .messageNotSent || problem == .messageUnknown
        notice = Notice(problem: problem, paneID: paneID, message: keepsMessage ? firstMessage : nil)
        return nil
    }

    /// 看過結果後打開對話(沒有對話可開是 `nil`);訊息不寫進草稿。
    public func openNotice() -> Created? {
        isNoticeOpened = true
        return notice?.paneID.map { Created(paneID: $0, unsentMessage: nil) }
    }

    /// 主機的狀況和表單上的不一樣了:重讀能新增什麼與清單。
    private func reload(after reason: CreationRefusal, _ connections: Connections) async {
        switch reason {
        case .turnedOff, .agentNotInstalled:
            if let reload = connections.reload { update(await reload()) }
            await load()
        case .chatUnavailable, .optionUnavailable, .projectNotFound, .workspaceNotFound, .botNotFound:
            await load()
        case .nameTaken, .invalidName, .workspaceNameTaken, .folderNotAllowed, .folderNotFound, .setupChoiceRequired, .refused:
            break
        }
    }

    private func text(for reason: CreationRefusal) -> String {
        switch reason {
        case .nameTaken: String(localized: "That name is already used. Choose another one.")
        case .invalidName: String(localized: "That name isn’t allowed. Try a shorter name without special characters.")
        case .turnedOff: String(localized: "This is turned off on your host.")
        case .agentNotInstalled: String(localized: "That agent isn’t installed on your host. Choose another one.")
        case .chatUnavailable: String(localized: "This agent can’t be used in chat on your host. Choose another way to open it or another agent.")
        case .optionUnavailable: String(localized: "A choice you made isn’t available on your host anymore. Choose again.")
        case .projectNotFound: String(localized: "That project isn’t on your host anymore. Choose another one.")
        case .workspaceNotFound: String(localized: "That workspace isn’t on your host anymore. Choose another one.")
        case .botNotFound: String(localized: "A Bot you chose isn’t on your host anymore. Choose again.")
        case .workspaceNameTaken: String(localized: "That workspace name is already used. Choose another one.")
        case .folderNotAllowed: String(localized: "Purrdr can’t use this folder. Choose another one.")
        case .folderNotFound: String(localized: "That folder isn’t on your host. Choose another one.")
        case .setupChoiceRequired:
            String(localized: "This project asks a setup question every time. Add the workspace in \(sourceName) on your host, then choose it here.")
        case .refused: String(localized: "Your host didn’t create it.")
        }
    }

    private func settle(_ id: String) {
        pending.removeAll { $0.id == id }
    }

    private func clearInput() {
        name = ""
        message = ""
        newWorkspaceName = ""
        members = []
    }

    private static var unknownMessage: String {
        String(localized: "Purrdr can’t tell whether this was created. Check your chats before you try again.")
    }

    private func fail(_ code: String, _ text: String) {
        failure = DisplayedError(text, category: "creation", code: code)
    }

    /// 主機已經建好的工作區:記下來並選它,再試不會另建一個。只在失敗當下選一次。
    private func adopt(_ id: String, for item: CreationRequest.Item) {
        guard case .project(let project) = item, let index = projects.firstIndex(where: { $0.id == project.projectID }) else { return }
        let name: String = if case .new(let name) = project.workspace { name } else { id }
        let workspace = CreationChoice(id: id, name: name)
        adopted = (project.projectID, workspace)
        if !projects[index].workspaces.contains(where: { $0.id == id }) { projects[index].workspaces.append(workspace) }
        projectID = project.projectID
        workspaceID = id
    }
}
