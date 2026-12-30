import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 選單、選擇頁與表單共用的名稱與圖示(#1712,乙案)。
extension NewItemChoice {
    /// 選單上的名稱。
    var title: String {
        switch self {
        case .chat: String(localized: "New Item Chat Entry")
        case .source(_, .project): String(localized: "Project")
        case .source(_, .bot): String(localized: "Bot")
        case .source(_, .botGroup): String(localized: "Bot Group")
        }
    }

    var symbol: String {
        switch self {
        case .chat: "bubble.left"
        case .source(_, .project): "folder"
        case .source(_, .bot): "person.crop.circle"
        case .source(_, .botGroup): "person.3"
        }
    }

    var identifier: String {
        switch self {
        case .chat: "newItem.chat"
        case .source(let sourceID, let kind): "newItem.\(sourceID).\(kind.rawValue)"
        }
    }
}

extension CreationUnavailableReason {
    var text: String {
        switch self {
        case .featureDisabled: String(localized: "Turned off on your host")
        case .outdated: String(localized: "Needs a newer version on your host")
        case .other: String(localized: "Not available on this host")
        }
    }
}

/// 一項:名稱,用不了時下面寫原因。選單與選擇頁共用。
struct NewItemLabel: View {
    let entry: NewItemEntry

    var body: some View {
        Label {
            Text(verbatim: entry.choice.title)
            if let reason = entry.unavailable { Text(verbatim: reason.text) }
        } icon: {
            Image(systemName: entry.choice.symbol)
        }
    }
}

/// 沒經過「＋」選單進來(鍵盤快捷鍵等)、又不只一種可新增:先問要新增什麼。
struct NewItemChooserView: View {
    let sections: [NewItemSection]
    let hostPicker: HostPickerModel
    let choose: (NewItemChoice) -> Void

    var body: some View {
        Form {
            Group {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.entries) { entry in
                            Button { choose(entry.choice) } label: { NewItemLabel(entry: entry) }
                                .listAction()
                                .disabled(entry.unavailable != nil)
                                .accessibilityIdentifier(entry.choice.identifier)
                        }
                    } header: {
                        if let title = section.title {
                            Text(verbatim: title).foregroundStyle(.palette(.inkSecondary))
                        }
                    }
                }
            }
            .listRow()
        }
        .appGroupedList()
        .navigationTitle("New")
        .hidesCollapsedTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                HostMenuButton(model: hostPicker, identifier: "newChat.host")
            }
        }
    }
}

/// 專案、Bot、Bot 群組的表單(#1712)。和新增聊天一樣是推入的一頁;有未送出的輸入時離開先確認。
struct SourceCreationView: View {
    /// 認得的權限模式(Claude Code 的模式代號)用 app 既有的名稱,其餘照主機給的。
    nonisolated static func permissionName(of mode: String) -> String {
        if mode == "manual" { return String(localized: "Ask Every Time") }
        return AgentPermissionMode(rawValue: mode)?.displayName ?? mode
    }

    @Bindable var model: SourceCreationModel
    /// 主機現在回報的這個來源;變了就更新 model。
    let source: CreationSource?
    /// 只有一種能新增時,其他用不了的原因寫在表單最下面。
    let unavailable: [NewItemEntry]
    let hostPicker: HostPickerModel
    let onLeave: () -> Void
    /// 換主機、確認捨棄:丟掉這一份表單。
    let onDiscard: () -> Void
    let onCreated: (SourceCreationModel.Created) -> Void
    @State private var confirmingLeave = false

    init(
        model: SourceCreationModel, source: CreationSource?, unavailable: [NewItemEntry], hostPicker: HostPickerModel,
        onLeave: @escaping () -> Void, onDiscard: @escaping () -> Void, onCreated: @escaping (SourceCreationModel.Created) -> Void
    ) {
        self.model = model
        self.source = source
        self.unavailable = unavailable
        self.hostPicker = hostPicker
        self.onLeave = onLeave
        self.onDiscard = onDiscard
        self.onCreated = onCreated
    }

    /// 有打了字會遺失才攔返回。
    private var interceptsBack: Bool { model.hasUnsentInput }

    private var title: LocalizedStringKey {
        switch model.kind {
        case .project: "New in Project"
        case .bot: "New Bot"
        case .botGroup: "New Bot Group"
        }
    }

    var body: some View {
        Form {
            Group {
                if let failure = model.loadFailure {
                    Section {
                        ErrorLabel(failure.text, area: "SourceCreationView", error: failure.descriptor)
                            .accessibilityIdentifier("newItem.loadError")
                        Button("Try Again") { Task { await model.load() } }
                            .listAction()
                    }
                }
                if model.isLoading {
                    Section {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("newItem.loading")
                    }
                }
                switch model.kind {
                case .project: projectSections
                case .bot: botSections
                case .botGroup: groupSections
                }
                if let reason = model.readOnlyReason {
                    Section {
                        Label(reason, systemImage: "lock")
                            .foregroundStyle(.palette(.inkSecondary))
                            .keepsIconColor()
                            .accessibilityIdentifier("newItem.readOnly")
                    }
                }
                if let reason = model.unavailableReason {
                    Section {
                        Label(reason, systemImage: "wifi.slash")
                            .foregroundStyle(.palette(.inkSecondary))
                            .keepsIconColor()
                            .accessibilityIdentifier("newItem.unavailable")
                    }
                }
                if let error = model.failure {
                    Section {
                        ErrorLabel(error.text, area: "SourceCreationView", error: error.descriptor)
                            .accessibilityIdentifier("newItem.error")
                    }
                }
                if let notice = model.notice {
                    noticeSection(notice)
                } else {
                    submitSection
                }
            }
            .listRow()
        }
        .accessibilityIdentifier("newItem.page")
        .scrollDismissesKeyboard(.immediately)
        .appGroupedList()
        .navigationTitle(title)
        .hidesCollapsedTitle()
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        .navigationBarBackButtonHidden(interceptsBack)
        #endif
        .task(id: ObjectIdentifier(model)) { await model.load() }
        .task(id: model.choicesQuery) { await model.loadChoices() }
        .onChange(of: source) { _, source in
            let wasUnavailable = model.unavailableReason != nil
            model.update(source)
            if wasUnavailable, model.unavailableReason == nil { Task { await model.load() } }
        }
        .toolbar {
            if interceptsBack {
                ToolbarItem(placement: .navigation) {
                    Button { confirmingLeave = true } label: { Image(systemName: "chevron.left") }
                        .iconMonochrome()
                        .disabled(model.isSubmitting)
                        .accessibilityLabel(Text("Back"))
                        .accessibilityIdentifier("newItem.back")
                        .confirmationDialog("Discard what you entered?", isPresented: $confirmingLeave, titleVisibility: .visible) {
                            Button("Discard", role: .destructive, action: onLeave)
                            Button("Keep Editing", role: .cancel) {}
                        } message: {
                            if model.mayAlreadyBeCreated {
                                Text("It may already have been created. Check your chats first.")
                            }
                        }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                HostMenuButton(
                    model: hostPicker, identifier: "newChat.host",
                    discard: .init(
                        hasInput: model.hasUnsentInput, title: "Discard what you entered?",
                        warning: model.mayAlreadyBeCreated ? "It may already have been created. Check your chats first." : nil,
                        action: onDiscard))
                    .disabled(model.isSubmitting)
            }
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title).foregroundStyle(.palette(.inkSecondary))
    }

    // MARK: 專案

    @ViewBuilder
    private var projectSections: some View {
        Section {
            if !model.projects.isEmpty {
                Picker("Project", selection: $model.projectID) {
                    ForEach(model.projects) { project in
                        Text(verbatim: project.name).tag(Optional(project.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("newItem.project")
            }
            if model.canBrowseFolders {
                NavigationLink {
                    SourceFolderPage(model: model)
                } label: {
                    HStack {
                        NewChatRowLabel(
                            title: Text("Add Another Folder…"), titleLines: 2,
                            detail: chosenFolder.map { .init(text: $0, font: .purrdr(.identifier), identifier: "newItem.chosenFolder") })
                        Spacer(minLength: 8)
                        if model.isAddingFolder {
                            ProgressView()
                        } else if chosenFolder != nil {
                            // iconColor:exempt 勾選列尾的選中打勾
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                }
                .disabled(model.isAddingFolder)
                .accessibilityIdentifier("newItem.addFolder")
            }
        } header: {
            header("Project")
        } footer: {
            if let note = folderCreationNote {
                Text(note)
                    .accessibilityIdentifier("newItem.folderNeedsFileManagement")
            }
        }

        if let project = model.selectedProject {
            Section {
                Picker(String(localized: "Project Workspace Header"), selection: $model.workspaceID) {
                    if project.canAddWorkspace {
                        Text("New Project Workspace").tag(String?.none)
                    }
                    ForEach(project.workspaces) { workspace in
                        Text(verbatim: workspace.name).tag(Optional(workspace.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("newItem.workspace")
                if project.canAddWorkspace, model.workspaceID == nil {
                    TextField("Project Workspace Name", text: $model.newWorkspaceName, prompt: Text("Name the new Workspace"))
                        .inputFieldTint()
                        .accessibilityIdentifier("newItem.workspaceName")
                }
            } header: {
                header("Project Workspace Header")
            } footer: {
                if project.canAddWorkspace {
                    Text("A new Workspace is a separate copy of the project, so it won’t affect work in progress.")
                } else if project.workspaces.isEmpty {
                    Text("This project has no Workspace you can use. Choose another project.")
                }
            }
        }

        agentSection

        if !model.openings.isEmpty {
            Section {
                Picker("Open As", selection: $model.opening) {
                    ForEach(model.openings, id: \.self) { opening in
                        Text(opening == .chat ? "Chat" : "Command Line").tag(opening)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("newItem.openMode")
            } header: {
                header("Open As")
            }
        }

        launchOptionsSection

        Section {
            TextField("First Message", text: $model.message, prompt: Text("What should the agent do?"), axis: .vertical)
                .inputFieldTint()
                .lineLimit(3...8)
                .accessibilityIdentifier("newItem.message")
        } header: {
            header("First Message (Optional)")
        }
    }

    /// 為什麼不能當場新增資料夾;可以時沒有說明。
    private var folderCreationNote: LocalizedStringKey? {
        switch model.folderCreationState {
        case .offline: "Your host can’t be reached, so you can’t add a new folder right now."
        case .needsNewerHostService: "To add a new folder here, update Purrdr on this host."
        case .switchedOff: "To add a new folder here, turn on File Management for this host in Settings."
        case .available, .checking, nil: nil
        }
    }

    /// 剛加進來、而且還選著的資料夾。
    private var chosenFolder: String? { model.addedFolder }

    // MARK: Bot

    private var nameSection: some View {
        Section {
            TextField(
                "Name", text: $model.name,
                prompt: model.kind == .bot ? Text("Give your Bot a name") : Text("Group Name"))
                .inputFieldTint()
                .accessibilityIdentifier("newItem.name")
        } header: {
            header("Name")
        }
    }

    @ViewBuilder
    private var botSections: some View {
        nameSection
        if !model.projects.isEmpty {
            Section {
                Picker("Project", selection: $model.projectID) {
                    Text("None").tag(String?.none)
                    ForEach(model.projects) { project in
                        Text(verbatim: project.name).tag(Optional(project.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("newItem.botProject")
            } header: {
                header("Project")
            } footer: {
                Text("With a project, your Bot can use what’s in it. Without one, it works in its own folder.")
            }
        }
        agentSection
        launchOptionsSection
        if !model.permissionModes.isEmpty {
            Section {
                Picker("Permissions", selection: $model.permissionMode) {
                    Text("Default").tag(String?.none)
                    ForEach(model.permissionModes, id: \.self) { mode in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: Self.permissionName(of: mode))
                            if model.isPermissionModeUnavailable(mode) {
                                Text("Not available with this model")
                                    .font(.footnote)
                                    .foregroundStyle(.palette(.inkSecondary))
                            }
                        }
                        .tag(Optional(mode))
                        .selectionDisabled(model.isPermissionModeUnavailable(mode))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("newItem.permissionMode")
            } header: {
                header("Permissions")
            }
        }
    }

    // MARK: Bot 群組

    @ViewBuilder
    private var groupSections: some View {
        nameSection
        Section {
            if model.bots.isEmpty {
                Text("Create a Bot first, then you can add it to a group.")
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("newItem.noBots")
            }
            ForEach(model.bots) { bot in
                let isMember = model.members.contains(bot.id)
                Button {
                    model.toggleMember(bot.id)
                } label: {
                    HStack {
                        Text(verbatim: bot.name)
                        Spacer(minLength: 8)
                        // iconColor:exempt 勾選列尾的選中打勾
                        if isMember { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .listAction()
                .disabled(!isMember && model.isGroupFull)
                .accessibilityAddTraits(isMember ? .isSelected : [])
                .accessibilityIdentifier("newItem.member.\(bot.id)")
            }
        } header: {
            header("Members")
        } footer: {
            if model.isGroupFull { Text("A group can have up to 32 Bots.") }
        }
    }

    // MARK: 共用

    private var agentSection: some View {
        Section {
            if model.agents.isEmpty {
                if !model.isLoading, model.loadFailure == nil {
                    Text("No agent is available on your host.")
                        .foregroundStyle(.palette(.inkSecondary))
                        .accessibilityIdentifier("newItem.noAgents")
                }
            } else {
                Picker("Agent", selection: $model.agentID) {
                    ForEach(model.agents) { agent in
                        Text(verbatim: Self.agentName(of: agent.id)).tag(agent.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("newItem.agent")
            }
        } header: {
            header("Agent")
        }
    }

    /// app 認得的 Agent 用它的名稱,其他照主機給的。
    nonisolated static func agentName(of agent: String) -> String {
        AgentCatalog.profile(for: AgentID(herdrName: agent)).presentation.displayName ?? agent
    }

    private var launchOptionsSection: some View {
        LaunchOptionRows(choices: model.launchChoices, model: $model.model, effort: $model.effort, prefix: "newItem")
    }

    private func noticeText(_ problem: SourceCreationModel.Notice.Problem) -> LocalizedStringKey {
        switch problem {
        case .messageNotSent: "Created, but your first message wasn’t sent."
        case .messageUnknown: "Created, but Purrdr can’t tell whether your first message arrived. Check the chat before you send it again."
        case .appearsLater: "Created. It will show up in your chats shortly."
        case .chatNotOpened: "Your Bot was created, but its chat wasn’t opened. Open the Bot on your host to start."
        }
    }

    private func noticeSection(_ notice: SourceCreationModel.Notice) -> some View {
        Section {
            Label(noticeText(notice.problem), systemImage: "exclamationmark.bubble")
                .keepsIconColor()
                .accessibilityIdentifier("newItem.notice")
            if let message = notice.message {
                Text(verbatim: message)
                    .textSelection(.enabled)
                Button("Copy", systemImage: "document.on.document") { Clipboard.copy(message) }
                    .listAction()
                    .accessibilityIdentifier("newItem.copyMessage")
            }
            Button(notice.paneID == nil ? "Done" : "Open Chat") {
                if let created = model.openNotice() { onCreated(created) } else { onLeave() }
            }
            .listAction()
            .accessibilityIdentifier("newItem.open")
        }
    }

    private var submitSection: some View {
        Section {
            Button {
                Task {
                    if let created = await model.submit() { onCreated(created) }
                }
            } label: {
                BusyButtonLabel(
                    title: model.kind == .project ? "Start" : "Create", busyTitle: model.kind == .project ? "Starting…" : "Creating…",
                    isBusy: model.isSubmitting)
            }
            .primaryInlineButton()
            .frame(maxWidth: .infinity)
            .disabled(!model.canSubmit && !model.isSubmitting)
            .allowsHitTesting(!model.isSubmitting)
            .accessibilityIdentifier("newItem.submit")
            .listRowInsets(EdgeInsets())
            .clearRow()
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(unavailable) { entry in
                    Text("\(entry.choice.title): \(entry.unavailable?.text ?? "")")
                }
            }
        }
    }
}

/// 「加入其他資料夾…」:沿用新增聊天的資料夾瀏覽,多了當場新增資料夾。
private struct SourceFolderPage: View {
    let model: SourceCreationModel
    @State private var picker: FolderPickerModel?
    @Environment(\.dismiss) private var dismiss

    init(model: SourceCreationModel) {
        self.model = model
        _picker = State(wrappedValue: model.makeFolderPicker())
    }

    var body: some View {
        if let picker {
            FolderPickerView(model: picker, addsProject: true) { path in
                dismiss()
                Task { await model.addFolder(path) }
            }
        }
    }
}
