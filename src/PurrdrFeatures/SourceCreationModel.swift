import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 在一個對話來源新增專案、Bot 或 Bot 群組的表單(#1712)。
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

    public let kind: CreationKind
    public let sourceID: String
    public let sourceName: String
    public private(set) var projects: [CreationProject]
    public private(set) var agents: [CreationAgent]
    public private(set) var bots: [CreationChoice]
    public private(set) var permissionModes: [CreationChoice]
    public private(set) var openModes: [CreationOpenMode]
    /// 主機現在不能建立這一種(來源斷線、功能被關掉)時的說明;輸入的內容留著。
    public private(set) var unavailableReason: String?
    /// 主機建好了、但 Agent 沒啟動的工作區:清單重讀後仍要留著。
    private var adopted: (project: CreationProject, workspace: CreationChoice)?

    public var name = ""
    /// 專案:要在哪個專案(或資料夾)開。
    public var location: CreationRequest.ProjectLocation? {
        didSet { if location != oldValue { workspaceID = nil } }
    }
    /// 沿用的現有工作區;`nil` 開新的。
    public var workspaceID: String?
    /// Bot 的專案;`nil` 不指定。
    public var botProjectID: String?
    public var agentID: String = "" {
        didSet {
            guard agentID != oldValue else { return }
            model = nil
            effort = nil
        }
    }
    public var model: String? {
        didSet {
            guard model != oldValue else { return }
            if let effort, !effortChoices.contains(where: { $0.value == effort }) { self.effort = nil }
        }
    }
    public var effort: String?
    public var permissionMode: String?
    public var openMode: CreationOpenMode?
    public var message = ""
    public private(set) var members: [String] = []

    public private(set) var isSubmitting = false
    public private(set) var readOnlyReason: String?
    public private(set) var failure: DisplayedError?
    /// 能不能瀏覽主機資料夾(「加入其他資料夾…」);`loadAccess()` 查過才開。
    public private(set) var canBrowseFolders = false

    /// 建好了但第一則訊息沒送到,而且開的是命令列(草稿看不到):留在表單上顯示並可拷貝。
    public private(set) var undelivered: Undelivered?
    public struct Undelivered: Equatable, Sendable {
        public var paneID: String
        public var message: String
    }
    /// 看過沒送到的訊息後打開對話;訊息不寫進草稿。
    public func openUndelivered() -> Created? {
        undelivered.map { Created(paneID: $0.paneID, unsentMessage: nil) }
    }
    /// 能不能當場新增資料夾;`loadAccess()` 照檔案管理的閘門查(離線、主機能力、開關)。
    public private(set) var folderCreationState: FileManagementGate.State?
    private let folderGate: FileManagementGate?
    private let reload: (@MainActor () async -> CreationSource?)?

    private let creator: any SourceCreating
    private let isReadOnlyDevice: @Sendable () async -> Bool
    private let folders: (any NewChatFolderBrowsing)?
    private let makeFolder: (@Sendable (String) async throws -> Void)?
    private let makeID: @Sendable () -> String
    /// 送出了、還不知道有沒有建立:離開再回來要沿用同一份(`CreationForms`)。
    public var isUnresolved: Bool { isSubmitting || failure?.descriptor.code == "unknown" }

    /// 上一次送出、還不知道結果的內容與識別碼:內容一樣就沿用,重送不會建立兩份。
    private var pending: (item: CreationRequest.Item, id: String)?

    public init(
        kind: CreationKind, source: CreationSource, creator: any SourceCreating,
        isReadOnlyDevice: @escaping @Sendable () async -> Bool,
        makeID: @escaping @Sendable () -> String = { UUID().uuidString },
        folders: (any NewChatFolderBrowsing)? = nil, makeFolder: (@Sendable (String) async throws -> Void)? = nil,
        folderGate: FileManagementGate? = nil, reload: (@MainActor () async -> CreationSource?)? = nil
    ) {
        self.folderGate = folderGate
        self.reload = reload
        self.folders = folders
        self.makeFolder = makeFolder
        self.kind = kind
        sourceID = source.id
        sourceName = source.name
        projects = source.projects
        agents = source.agents
        bots = source.bots
        permissionModes = source.permissionModes
        openModes = source.openModes
        self.creator = creator
        self.isReadOnlyDevice = isReadOnlyDevice
        self.makeID = makeID
        agentID = agents.first { $0.unavailable == nil }?.id ?? ""
        location = projects.first.map { .project(id: $0.id) }
        openMode = openModes.first
    }

    /// 主機能新增的清單變了(重連、重讀)。`nil` 是這個來源現在不在。
    public func update(_ source: CreationSource?) {
        guard let source, source.offers.contains(where: { $0.kind == kind.rawValue && $0.unavailable == nil }) else {
            unavailableReason = String(localized: "Your host can’t create this right now. What you entered is kept.")
            return
        }
        unavailableReason = nil
        projects = source.projects
        agents = source.agents
        bots = source.bots
        permissionModes = source.permissionModes
        openModes = source.openModes
        if !agents.contains(where: { $0.id == agentID && $0.unavailable == nil }) {
            agentID = agents.first { $0.unavailable == nil }?.id ?? ""
        }
        if let adopted { list(adopted.project, adopted.workspace) }
        if case .project(let id) = location, !projects.contains(where: { $0.id == id }) { location = nil }
        if location == nil { location = projects.first.map { .project(id: $0.id) } }
        if let workspaceID, selectedProject?.workspaces.contains(where: { $0.id == workspaceID }) != true { self.workspaceID = nil }
        if let botProjectID, !projects.contains(where: { $0.id == botProjectID }) { self.botProjectID = nil }
        members.removeAll { id in !bots.contains { $0.id == id } }
        if let permissionMode, !permissionModes.contains(where: { $0.id == permissionMode }) { self.permissionMode = nil }
        if openMode.map(openModes.contains) != true { openMode = openModes.first }
    }

    // MARK: 選項

    public var agent: CreationAgent? { agents.first { $0.id == agentID } }

    public var launchChoices: LaunchChoices {
        LaunchChoices(options: agent?.options, model: model)
    }

    public var modelChoices: [AgentLaunchOptions.Model] { launchChoices.modelChoices }
    public var effortChoices: [AgentLaunchOptions.Effort] { launchChoices.effortChoices }
    public var effortMayBeIgnored: Bool { launchChoices.effortMayBeIgnored }

    /// 選了的既有專案(可以挑它的工作區)。
    public var selectedProject: CreationProject? {
        guard case .project(let id) = location else { return nil }
        return projects.first { $0.id == id }
    }

    /// 「加入其他資料夾…」選定。已經是專案的資料夾由主機認得,這裡只記路徑。
    public func chooseFolder(_ path: String) {
        location = .folder(path: path)
        failure = nil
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

    public var hasUnsentInput: Bool { !trimmedName.isEmpty || !trimmedMessage.isEmpty || !members.isEmpty }

    private var item: CreationRequest.Item? {
        let usableAgent = agent.flatMap { $0.unavailable == nil ? $0.id : nil }
        let sentModel = modelChoices.contains { $0.value == model } ? model : nil
        let sentEffort = effortChoices.contains { $0.value == effort } ? effort : nil
        switch kind {
        case .project:
            guard let location, let usableAgent else { return nil }
            let workspace: CreationRequest.Workspace? =
                selectedProject == nil ? nil : workspaceID.map { .existing(id: $0) } ?? .new
            return .project(.init(
                location: location, workspace: workspace, agent: usableAgent, openMode: openMode, model: sentModel, effort: sentEffort,
                firstMessage: trimmedMessage.isEmpty ? nil : trimmedMessage))
        case .bot:
            guard !trimmedName.isEmpty, let usableAgent else { return nil }
            return .bot(.init(
                name: trimmedName, projectID: botProjectID, agent: usableAgent, model: sentModel, effort: sentEffort,
                permissionMode: permissionMode))
        case .botGroup:
            guard !trimmedName.isEmpty, (1...Self.groupLimit).contains(members.count) else { return nil }
            return .botGroup(.init(name: trimmedName, botIDs: members))
        }
    }

    public var canSubmit: Bool { !isSubmitting && undelivered == nil && readOnlyReason == nil && unavailableReason == nil && item != nil }

    public func loadAccess() async {
        readOnlyReason = await isReadOnlyDevice() ? HostErrorText.message(for: HostServiceError.readOnlyDevice) : nil
        canBrowseFolders = await folders?.browsingAvailability() == .available
        await folderGate?.refresh()
        folderCreationState = folderGate?.state
    }

    /// 「加入其他資料夾…」的資料夾瀏覽;`makeFolder` 有值時可以當場新增資料夾。
    public func makeFolderPicker() -> FolderPickerModel? {
        guard let folders else { return nil }
        let canCreate = readOnlyReason == nil && (folderGate == nil || folderCreationState == .available)
        return FolderPickerModel(folders: folders, start: nil, makeFolder: canCreate ? makeFolder : nil)
    }

    /// 送出。成功回傳要打開的對話;其他情況原因放在 `failure`,不自動重試。
    public func submit() async -> Created? {
        guard canSubmit, let item else { return nil }
        let id = pending?.item == item ? pending!.id : makeID()
        pending = (item, id)
        isSubmitting = true
        failure = nil
        defer { isSubmitting = false }
        let result: CreationResult
        do {
            result = try await creator.create(.init(requestID: id, sourceID: sourceID, item: item))
        } catch HostServiceError.readOnlyDevice {
            pending = nil
            readOnlyReason = HostErrorText.message(for: HostServiceError.readOnlyDevice)
            return nil
        } catch let notSent as CreationNotSent {
            fail("notSent", String(localized: "This wasn’t sent to your host, so nothing was created.") + " " + HostErrorText.message(for: notSent.cause))
            return nil
        } catch {
            // 分不出主機收了沒:照「不知道」處理,留著識別碼。
            fail("unknown", Self.unknownMessage)
            return nil
        }
        if result != .unknown { pending = nil }
        switch result {
        case .created(let paneID, let delivered):
            var unsent: String?
            if case .project(let project) = item, !delivered {
                if project.openMode == .terminal, let message = project.firstMessage {
                    undelivered = Undelivered(paneID: paneID, message: message)
                    return nil
                }
                unsent = project.firstMessage
            }
            return Created(paneID: paneID, unsentMessage: unsent)
        case .nameTaken:
            fail("nameTaken", String(localized: "That name is already used. Choose another one."))
        case .invalidName:
            fail("invalidName", String(localized: "That name isn’t allowed. Try a shorter name without special characters."))
        case .featureDisabled:
            fail("featureDisabled", String(localized: "This is turned off on your host."))
        case .agentNotInstalled:
            fail("agentNotInstalled", String(localized: "That agent isn’t installed on your host. Choose another one."))
        case .folderNotAllowed:
            fail("folderNotAllowed", String(localized: "Purrdr can’t use this folder. Choose another one."))
        case .agentNotStarted(let project, let workspace):
            adopt(project, workspace)
            fail("agentNotStarted", String(localized: "The workspace was created, but the agent didn’t start. Try again to start it there."))
        case .unknown:
            fail("unknown", Self.unknownMessage)
        }
        if result == .featureDisabled || result == .agentNotInstalled, let reload { update(await reload()) }
        return nil
    }

    private static var unknownMessage: String {
        String(localized: "Purrdr can’t tell whether this was created. Check your chats before you try again.")
    }

    private func fail(_ code: String, _ text: String) {
        failure = DisplayedError(text, category: "creation", code: code)
    }

    /// 主機已經建好的工作區:記下來並選它,再試不會另建一個。只在失敗當下選一次。
    private func adopt(_ project: CreationProject, _ workspace: CreationChoice) {
        adopted = (project, workspace)
        list(project, workspace)
        location = .project(id: project.id)
        workspaceID = workspace.id
    }

    /// 清單重讀後主機建好的工作區仍要列得到。
    private func list(_ project: CreationProject, _ workspace: CreationChoice) {
        var project = project
        let index = projects.firstIndex { $0.id == project.id }
        if let index { project.workspaces = projects[index].workspaces }
        if !project.workspaces.contains(where: { $0.id == workspace.id }) { project.workspaces.append(workspace) }
        if let index { projects[index] = project } else { projects.append(project) }
    }
}
