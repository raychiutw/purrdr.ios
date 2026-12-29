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
        case .agentNotInstalled: String(localized: "No agent is installed on your host")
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

/// 「＋」:能新增不只一種時是選單,否則按下去直接新增。
struct NewItemPlusButton: View {
    let title: LocalizedStringKey
    let identifier: String
    let sections: [NewItemSection]?
    let choose: (NewItemChoice) -> Void
    let action: () -> Void

    var body: some View {
        if let sections {
            Menu {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.entries) { entry in
                            Button { choose(entry.choice) } label: { NewItemLabel(entry: entry) }
                                .disabled(entry.unavailable != nil)
                                .accessibilityIdentifier(entry.choice.identifier)
                        }
                    } header: {
                        if let title = section.title { Text(verbatim: title) }
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .brandSolidLabel()
            }
            .menuStyle(.button)
            .brandSolidButtonStyle(isCircle: true)
            .buttonBorderShape(.circle)
            .accessibilityLabel(Text(title))
            .accessibilityIdentifier(identifier)
        } else {
            TopBarPlusButton(title: title, identifier: identifier, action: action)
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
    @Bindable var model: SourceCreationModel
    /// 主機現在回報的這個來源;變了就更新 model。
    let source: CreationSource?
    /// 只有一種能新增時,其他用不了的原因寫在表單最下面。
    let unavailable: [NewItemEntry]
    let hostPicker: HostPickerModel
    let onLeave: () -> Void
    let onCreated: (SourceCreationModel.Created) -> Void
    @State private var confirmingLeave = false

    init(
        model: SourceCreationModel, source: CreationSource?, unavailable: [NewItemEntry], hostPicker: HostPickerModel,
        onLeave: @escaping () -> Void, onCreated: @escaping (SourceCreationModel.Created) -> Void
    ) {
        self.model = model
        self.source = source
        self.unavailable = unavailable
        self.hostPicker = hostPicker
        self.onLeave = onLeave
        self.onCreated = onCreated
    }

    private var interceptsBack: Bool { model.hasUnsentInput || model.isSubmitting }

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
                submitSection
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
        .task(id: ObjectIdentifier(model)) { await model.loadAccess() }
        .onChange(of: source) { _, source in model.update(source) }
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
                        }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                HostMenuButton(model: hostPicker, identifier: "newChat.host")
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
                Picker("Project", selection: $model.location) {
                    ForEach(model.projects) { project in
                        Text(verbatim: project.name).tag(Optional(CreationRequest.ProjectLocation.project(id: project.id)))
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
                        // iconColor:exempt 勾選列尾的選中打勾
                        if chosenFolder != nil { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .accessibilityIdentifier("newItem.addFolder")
            }
        } header: {
            header("Project")
        } footer: {
            if model.folderCreationNeedsFileManagement {
                Text("To add a new folder here, turn on File Management for this host in Settings.")
                    .accessibilityIdentifier("newItem.folderNeedsFileManagement")
            }
        }

        if let project = model.selectedProject {
            Section {
                Picker(String(localized: "Project Workspace Header"), selection: $model.workspaceID) {
                    Text("New Workspace").tag(String?.none)
                    ForEach(project.workspaces) { workspace in
                        Text(verbatim: workspace.name).tag(Optional(workspace.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("newItem.workspace")
            } header: {
                header("Project Workspace Header")
            } footer: {
                Text("A new Workspace is a separate copy of the project, so it won’t affect work in progress.")
            }
        }

        agentSection

        if !model.openModes.isEmpty {
            Section {
                Picker("Open As", selection: $model.openMode) {
                    ForEach(model.openModes, id: \.self) { mode in
                        Text(mode == .chat ? "Chat" : "Command Line").tag(Optional(mode))
                    }
                }
                .accessibilityIdentifier("newItem.openMode")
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

    private var chosenFolder: String? {
        if case .folder(let path) = model.location { path } else { nil }
    }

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
                Picker("Project", selection: $model.botProjectID) {
                    Text("None").tag(String?.none)
                    ForEach(model.projects) { project in
                        Text(verbatim: project.name).tag(Optional(project.id))
                    }
                }
                .accessibilityIdentifier("newItem.botProject")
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
                    ForEach(model.permissionModes) { mode in
                        Text(verbatim: mode.name).tag(Optional(mode.id))
                    }
                }
                .accessibilityIdentifier("newItem.permissionMode")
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
            Picker("Agent", selection: $model.agentID) {
                ForEach(model.agents) { agent in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: agent.name)
                        if let reason = agent.unavailable {
                            Text(verbatim: reason == .agentNotInstalled ? String(localized: "Not installed on your host") : reason.text)
                                .font(.footnote)
                                .foregroundStyle(.palette(.inkSecondary))
                        }
                    }
                    .tag(agent.id)
                    .selectionDisabled(agent.unavailable != nil)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("newItem.agent")
        } header: {
            header("Agent")
        }
    }

    @ViewBuilder
    private var launchOptionsSection: some View {
        if !model.modelChoices.isEmpty {
            Section {
                NavigationLink {
                    LaunchChoicePage(
                        title: "Model", defaultTitle: model.defaultModelDisplay,
                        choices: model.modelChoices.map { ($0.value, $0.display, nil) }, selection: $model.model, identifier: "newItem.model")
                } label: {
                    LabeledContent("Model") {
                        Text(verbatim: model.modelChoices.first { $0.value == model.model }?.display
                            ?? NewChatView.defaultLabel(model.defaultModelDisplay))
                    }
                }
                .accessibilityIdentifier("newItem.modelRow")
                if !model.effortChoices.isEmpty {
                    NavigationLink {
                        LaunchChoicePage(
                            title: "Reasoning Effort", defaultTitle: model.defaultEffortDisplay,
                            choices: model.effortChoices.map { ($0.value, $0.display, $0.badge) }, selection: $model.effort,
                            identifier: "newItem.effort")
                    } label: {
                        LabeledContent("Reasoning Effort") {
                            Text(verbatim: model.effortChoices.first { $0.value == model.effort }?.display
                                ?? NewChatView.defaultLabel(model.defaultEffortDisplay))
                        }
                    }
                    .accessibilityIdentifier("newItem.effortRow")
                }
            } header: {
                header("Model and Reasoning Effort")
            }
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
                model.chooseFolder(path)
                dismiss()
            }
        }
    }
}
