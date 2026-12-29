import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import PurrdrSSH
import SwiftUI

/// 新增對話(#272,原型 purrdr-screens 定案版):標題列中間是主機挑選鈕，下面是 Agent(攤開的勾選列,#313)、資料夾、第一則訊息，
/// 最下方「開始」。名稱由 herdr 用資料夾名，權限沿用 agent 自己的設定。
///
/// 從聊天 tab 往右 push 進來(#621,spec #612):左上系統「<」離開、有大標題,選主機是右上電腦圖示選單。
/// 資料夾瀏覽每往下一層也是 push。有未送出的輸入時離開先確認;開始中不能離開(主機上正在建立 workspace)。
public struct NewChatView: View {
    @Bindable var model: NewChatModel
    /// 右上電腦圖示選單的主機選擇(#245、#621)。
    let hostPicker: HostPickerModel?
    /// 離開新增聊天(左上「<」、確認放棄後)。
    let onLeave: () -> Void
    /// 開始了：新 workspace 與沒送出的第一則訊息(agent 停在啟動問題時)。
    let onStarted: (CreatedWorkspace, String?) -> Void

    public init(
        model: NewChatModel, hostPicker: HostPickerModel? = nil, onLeave: @escaping () -> Void,
        onStarted: @escaping (CreatedWorkspace, String?) -> Void
    ) {
        self.model = model
        self.hostPicker = hostPicker
        self.onLeave = onLeave
        self.onStarted = onStarted
    }

    @State private var confirmingLeave = false
    @State private var confirmingPermission = false
    /// 開始被 Agent 整合擋住前,使用者是否已確認權限模式(裝好整合後接著開始時沿用)。
    @State private var lastConfirmedPermission = false

    /// 有輸入或正在開始時系統返回鈕換成會確認的「<」(同時關掉左緣滑動返回)。
    private var interceptsBack: Bool { model.hasUnsentInput || model.isStarting }

    public var body: some View {
        form
            // 離開(返回、確認放棄、開好聊天後被收掉):agent 沒啟動成功時建了一半的 Workspace／Tab 關掉(成功時沒有東西要關)。
            // 往下推資料夾瀏覽時也會經過這裡:此時只會關掉上次開始失敗留下的半成品,下一次開始本來就會重建,沒有副作用。
            .onDisappear { [model] in Task { await model.discardUnstarted() } }
    }

    private var form: some View {
        Group {
            Form {
                Group {
                    modeSection
                    if model.mode == .newChat {
                        newChatSections
                    } else {
                        oldSessionSections
                    }

                    if let readOnlyReason = model.readOnlyReason {
                        Section {
                            Label(readOnlyReason, systemImage: "lock")
                                .foregroundStyle(.palette(.inkSecondary))
                                .keepsIconColor()
                                .accessibilityIdentifier("newChat.readOnly")
                        }
                    }

                    if let error = model.failure {
                        Section {
                            ErrorLabel(error.text, area: "NewChatView", error: error.descriptor)
                                .accessibilityIdentifier("newChat.error")
                        }
                    }

                    // Agent 設定沒好時先擋住(#828、#1487):正在設定或失敗原因加「再試一次」;好了自動接著開始。
                    if model.showsIntegrationNotice {
                        Section {
                            AgentIntegrationCard(
                                agentName: AgentIntegrationCopy.name(of: model.effectiveAgent), status: model.integrationStatus ?? .needsInstall,
                                canInstall: model.integration?.canInstall ?? false,
                                install: { Task { await model.installIntegration() } }, idPrefix: "newChat.integration")
                                .listRowInsets(EdgeInsets())
                                .clearRow()
                        }
                    }

                    startSection
                }
                .listRow()
            }
            // identifier 放在 `appGroupedList()` 之前:它疊的頂端淡模糊(#683)若在 identifier 之後,會被套上同一個 identifier,
            // UI 測試的 `newChat.page` 變成兩個,`firstMatch` 抓到 54pt 高的那條而不是捲動容器(`NewChatPageIdentifierTests`)。
            .accessibilityIdentifier("newChat.page")
            .scrollDismissesKeyboard(.immediately) // 第一則訊息可以換行,鍵盤沒有「完成」:捲動就收起
            .onChange(of: model.integrationStatus) { _, status in
                // 在這裡同意並裝好整合後,接著開始(不需重開 Agent,#828)。
                if case .installed = status, model.integrationBlocked { start(confirmedPermission: lastConfirmedPermission) }
            }
            .appGroupedList()
            .navigationTitle("New Chat")
            .hidesCollapsedTitle()
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            .navigationBarBackButtonHidden(interceptsBack)
            #endif
            .task(id: ObjectIdentifier(model)) { await model.loadAccess() }
            .task(id: ObjectIdentifier(model)) { await model.loadWorkspaces() }
            // 切到「舊的 session」才讀整台主機的清單。
            .task(id: model.mode) { if model.mode == .oldSession { await model.loadOldSessions() } }
            // Agent 或 session 變了就重讀模型與推理強度的清單。
            .task(id: model.launchOptionsKey) { await model.loadLaunchOptions() }
            .toolbar {
                if interceptsBack {
                    ToolbarItem(placement: .navigation) {
                        Button { confirmingLeave = true } label: { Image(systemName: "chevron.left") }
                            .iconMonochrome()
                            .disabled(model.isStarting)
                            .accessibilityLabel(Text("Back"))
                            .accessibilityIdentifier("newChat.back")
                            // 確認對話框掛在觸發的返回鈕上,錨定在鈕(#625)。
                            .confirmationDialog("Discard this new chat?", isPresented: $confirmingLeave, titleVisibility: .visible) {
                                Button("Discard", role: .destructive, action: onLeave)
                                Button("Keep Editing", role: .cancel) {}
                            }
                    }
                }
                if let hostPicker {
                    ToolbarItem(placement: .primaryAction) {
                        HostMenuButton(model: hostPicker, identifier: "newChat.host")
                            .disabled(model.isStarting)
                    }
                }
            }
        }
    }

    /// 第一步:新的聊天,或舊的 session。
    private var modeSection: some View {
        Section {
            Picker("Start", selection: $model.mode) {
                Text("New Chat").tag(NewChatModel.Mode.newChat)
                Text("Old Session").tag(NewChatModel.Mode.oldSession)
            }
            // 二選一也攤開成勾選列(DESIGN「選擇控制」,與下面的 Agent 選擇一致)。
            .pickerStyle(.inline)
            .labelsHidden()
            .disabled(model.isStarting)
            .accessibilityIdentifier("newChat.mode")
        }
    }

    // MARK: 新的聊天

    @ViewBuilder
    private var newChatSections: some View {
        Section {
            if model.availableAgents.isEmpty {
                // 系統空狀態(#626)。
                ContentUnavailableView(
                    "No Agents Turned On", systemImage: "bubble.left.and.bubble.right",
                    description: Text("No Agents are turned on for this host. Open Settings, choose this host, then Agent, to turn one on."))
                    .emptyStateLabels()
                    .clearRow()
                    .accessibilityIdentifier("newChat.noAgents")
            }
            Picker("Agent", selection: $model.selection) {
                ForEach(model.availableAgents, id: \.self) { agent in
                    Text(verbatim: AgentCatalog.profile(for: agent).presentation.displayName ?? agent.canonicalName).tag(NewChatModel.Selection.agent(agent))
                }
                // Shell 永遠在最後一列,不受主機的 Agent 開關影響(#845)。
                Text("Shell").tag(NewChatModel.Selection.shell)
            }
            // 選項攤開成勾選列(#313)。
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("newChat.agent")
        } header: {
            Text("What to Open")
                .foregroundStyle(.palette(.inkSecondary))
        }

        workspaceSection
        launchOptionsSection

        if model.supportsPermissionMode {
            permissionSection
        }

        Section {
            DisclosureGroup(model.selectedWorkspace == nil ? "Workspace and Tab Names" : "Tab Name") {
                if model.selectedWorkspace == nil {
                    nameField("Workspace Name", text: $model.workspaceName, identifier: "newChat.workspaceName")
                }
                nameField("Tab Name", text: $model.tabName, identifier: "newChat.tabName")
                Text(model.selectedWorkspace == nil ? "Leave these empty to use the folder’s name." : "Leave this empty to use the default name.")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }

        if !model.startsShell {
            Section {
                TextField("First Message", text: $model.message, prompt: Text("What should the agent do?"), axis: .vertical)
                    .inputFieldTint()
                    .lineLimit(3...8)
                    .accessibilityIdentifier("newChat.message")
            } header: {
                Text("First Message (Optional)")
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }
    }

    /// 欄位名稱一直看得到(打了字也在),分得出是 Workspace 還是 Tab。
    private func nameField(_ title: LocalizedStringKey, text: Binding<String>, identifier: String) -> some View {
        LabeledContent {
            TextField(title, text: text, prompt: Text("Optional"))
                .inputFieldTint()
                .multilineTextAlignment(.trailing)
                .accessibilityIdentifier(identifier)
        } label: {
            Text(title)
        }
    }

    /// Workspace 與資料夾合一(spec #1555):主機上開著的 Workspace,最下面「選擇其他資料夾…」= 新的 Workspace。
    private var workspaceSection: some View {
        Section {
            if model.canChooseExistingWorkspace {
                ForEach(model.workspaces) { workspace in
                    Button {
                        model.selectWorkspace(workspace.id)
                    } label: {
                        HStack {
                            NewChatRowLabel(
                                title: Text(verbatim: workspace.name ?? String(localized: "Untitled Workspace")),
                                detail: workspace.folder.map { .init(text: $0, font: .purrdr(.identifier)) })
                            Spacer(minLength: 8)
                            if model.placement == .existing(workspace.id) {
                                // iconColor:exempt 勾選列尾的選中打勾
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                    .listAction()
                    .accessibilityAddTraits(model.placement == .existing(workspace.id) ? .isSelected : [])
                    .accessibilityIdentifier("newChat.placement.\(workspace.id)")
                }
            }
            if model.canBrowseFolders {
                NavigationLink {
                    FolderPickerRoot(model: model)
                } label: {
                    HStack {
                        NewChatRowLabel(
                            title: Text("Choose Another Folder…"), titleLines: 2,
                            detail: model.hasChosenOtherFolder
                                ? .init(
                                    text: model.folder.trimmingCharacters(in: .whitespacesAndNewlines), font: .purrdr(.identifier),
                                    identifier: "newChat.chosenFolder")
                                : nil)
                        Spacer(minLength: 8)
                        // iconColor:exempt 勾選列尾的選中打勾
                        if model.hasChosenOtherFolder { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .accessibilityAddTraits(model.hasChosenOtherFolder ? .isSelected : [])
                .accessibilityIdentifier("newChat.chooseFolder")
            } else {
                // 主機服務太舊、不能瀏覽時才在主畫面輸入資料夾位置。
                TextField("Folder", text: $model.folder)
                    .inputFieldTint()
                    .font(.purrdr(.inlineCode(of: .body)))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    #endif
                    .onChange(of: model.folder) { _, _ in model.placement = .newWorkspace }
                    .accessibilityIdentifier("newChat.folder")
            }
        } header: {
            Text("Workspace")
                .foregroundStyle(.palette(.inkSecondary))
        } footer: {
            if !model.canBrowseFolders {
                if model.folderBrowsingNeedsUpdate {
                    // 主機服務太舊(#731):退回手動輸入,說明要更新。
                    Text(verbatim: HostServiceUpdateHint.folderBrowsing)
                        .accessibilityIdentifier("newChat.updateHostServiceHint")
                } else {
                    Text("Type the folder’s location on the host.")
                        .foregroundStyle(.palette(.inkSecondary))
                        .accessibilityIdentifier("newChat.fullPathHint")
                }
            } else if model.selectedWorkspace != nil {
                Text("A new Tab opens in this Workspace.")
                    .accessibilityIdentifier("newChat.placement.footer")
            }
        }
    }

    /// 模型與推理強度(選填):清單與預設都由主機回報,取不到時整區不出現。
    @ViewBuilder
    private var launchOptionsSection: some View {
        if model.showsModelRow {
            Section {
                NavigationLink {
                    LaunchChoicePage(
                        title: "Model", defaultTitle: model.defaultModelDisplay, choices: model.modelChoices.map { ($0.value, $0.display, nil) },
                        selection: $model.selectedModel, identifier: "newChat.model")
                } label: {
                    LabeledContent("Model") {
                        Text(verbatim: model.modelChoices.first { $0.value == model.selectedModel }?.display ?? Self.defaultLabel(model.defaultModelDisplay))
                    }
                }
                .accessibilityIdentifier("newChat.modelRow")
                if model.showsEffortRow {
                    NavigationLink {
                        LaunchChoicePage(
                            title: "Reasoning Effort", defaultTitle: model.defaultEffortDisplay,
                            choices: model.effortChoices.map { ($0.value, $0.display, $0.badge) }, selection: $model.selectedEffort,
                            identifier: "newChat.effort")
                    } label: {
                        LabeledContent("Reasoning Effort") {
                            Text(verbatim: model.effortChoices.first { $0.value == model.selectedEffort }?.display ?? Self.defaultLabel(model.defaultEffortDisplay))
                        }
                    }
                    .accessibilityIdentifier("newChat.effortRow")
                }
            } header: {
                Text("Model and Reasoning Effort")
                    .foregroundStyle(.palette(.inkSecondary))
            } footer: {
                if model.effortMayBeIgnored, model.selectedEffort != nil {
                    Text("Your host may override the reasoning effort.")
                        .accessibilityIdentifier("newChat.effortMayBeIgnored")
                }
            }
        }
    }

    /// 「預設(值)」;主機沒回報預設值時只寫「預設」。
    static func defaultLabel(_ value: String?) -> String {
        guard let value else { return String(localized: "Default") }
        return String(localized: "Default (\(value))")
    }

    // MARK: 舊的 session

    @ViewBuilder
    private var oldSessionSections: some View {
        oldSessionsSection
        if model.selectedSession != nil {
            launchOptionsSection
            if model.supportsPermissionMode { permissionSection }
            Section {
                TextField("Message", text: $model.message, prompt: Text("Say what’s next…"), axis: .vertical)
                    .inputFieldTint()
                    .lineLimit(3...8)
                    .accessibilityIdentifier("newChat.message")
            } header: {
                Text("Message")
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }
    }

    @ViewBuilder
    private var oldSessionsSection: some View {
        switch model.oldSessions {
        case .idle, .loading:
            // 讀整台主機的 session:同形狀的列骨架(#496)。
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(0..<3, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "Previous chat summary placeholder")
                            Text(verbatim: "Claude Code · garden · yesterday").font(.footnote)
                        }
                    }
                }
                .padding(.vertical, 4)
                .skeleton(identifier: "newChat.sessions.loading")
            } header: {
                Text("Old Sessions").foregroundStyle(.palette(.inkSecondary))
            }
        case .updateRequired(let commands):
            Section {
                HostServiceCommandRows(
                    message: HostServiceUpdateHint.resumeChatsCommand,
                    commands: commands, identifier: "newChat.sessions.update")
            } header: {
                Text("Old Sessions").foregroundStyle(.palette(.inkSecondary))
            }
        case .failed(let message):
            Section {
                ErrorLabel(message.text, area: "NewChatView", error: message.descriptor)
                    .accessibilityIdentifier("newChat.sessions.error")
                Button("Try Again") { Task { await model.loadOldSessions() } }
                    .listAction()
                    .accessibilityIdentifier("newChat.sessions.retry")
            } header: {
                Text("Old Sessions").foregroundStyle(.palette(.inkSecondary))
            }
        case .loaded(let sessions):
            Section {
                if sessions.isEmpty {
                    Text("No old sessions on this host.")
                        .foregroundStyle(.palette(.inkSecondary))
                        .accessibilityIdentifier("newChat.sessions.empty")
                }
                Picker("Old Session", selection: $model.selectedSessionID) {
                    ForEach(sessions) { session in
                        NewChatRowLabel(
                            title: Text(verbatim: session.summary ?? String(session.id.prefix(8))), titleLines: 2,
                            detail: .init(text: Self.subtitle(for: session), font: .footnote))
                        .tag(Optional(session.id))
                        .accessibilityIdentifier("newChat.session.\(session.id)")
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("newChat.sessions")
            } header: {
                Text("Old Sessions").foregroundStyle(.palette(.inkSecondary))
            } footer: {
                if model.mayListRunningSessions {
                    Text("This list may include sessions that are still open on the host.")
                        .accessibilityIdentifier("newChat.sessions.mayBeRunning")
                }
            }
        }
    }

    private var startSection: some View {
        Section {
            Button(action: tapStart) {
                BusyButtonLabel(
                    title: model.startsShell ? "Open Shell" : model.isResuming ? "Resume" : "Start New Chat",
                    busyTitle: "Starting…", isBusy: model.isStarting)
            }
            .primaryInlineButton()
            .frame(maxWidth: .infinity)
            .clearRow()
            // 開始中維持原來的大小與顏色,只擋再點一次。
            .disabled(!model.canStart && !model.isStarting)
            .allowsHitTesting(!model.isStarting)
            .accessibilityIdentifier("newChat.start")
            .confirmationDialog(
                model.permissionMode == .bypassPermissions ? "Skip permission checks?" : "Start in Auto mode?",
                isPresented: $confirmingPermission, titleVisibility: .visible
            ) {
                Button("Start") { start(confirmedPermission: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                if let message = model.permissionConfirmationMessage { Text(message) }
            }
            .listRowInsets(EdgeInsets())
            .clearRow()
        }
    }

    /// Claude Code 的權限模式;預設「沿用主機設定」。
    private var permissionSection: some View {
        Section {
            Picker("Permissions", selection: $model.permissionMode) {
                Text("Use Host Setting").tag(ClaudePermissionMode.agentDefault)
                Text("Ask Every Time").tag(ClaudePermissionMode.manual)
                Text("Accept Edits").tag(ClaudePermissionMode.acceptEdits)
                Text("Plan").tag(ClaudePermissionMode.plan)
                Text("Auto").tag(ClaudePermissionMode.auto)
                Text("Skip Permission Checks").tag(ClaudePermissionMode.bypassPermissions)
            }
            // 選項攤開成勾選列(#313)。
            .pickerStyle(.inline)
            .labelsHidden()
            .accessibilityIdentifier("newChat.permissionMode")
        } header: {
            Text("Permissions").foregroundStyle(.palette(.inkSecondary))
        }
    }

    /// 「Agent · 資料夾 · 時間」。主機服務的清單沒有輪數,所以只有這三項。
    private static func subtitle(for session: ResumableSession) -> String {
        let agent = session.agentKind.map { AgentID(herdrName: $0) }.map { AgentCatalog.profile(for: $0).presentation.displayName ?? $0.canonicalName } ?? ""
        var parts = [agent, session.cwd.map { HostPathSyntax.lastComponent($0).map(String.init) ?? $0 } ?? ""]
        if let modified = session.modified { parts.append(modified.formatted(.relative(presentation: .named))) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// 略過權限與自動模式每次開始前都先確認;其他模式直接開始。
    private func tapStart() {
        if model.permissionConfirmation == nil { start(confirmedPermission: false) } else { confirmingPermission = true }
    }

    private func start(confirmedPermission: Bool) {
        lastConfirmedPermission = confirmedPermission
        Task {
            if let created = await model.start(confirmedPermission: confirmedPermission) { onStarted(created, model.unsentMessage) }
        }
    }
}

/// 新增聊天勾選列的文字:標題與一行說明(資料夾位置,或 session 的 Agent、資料夾、時間)。
/// 一般字級限制行數;輔助使用字級完整換行、不截斷(#1555)。
struct NewChatRowLabel: View {
    struct Detail {
        let text: String
        let font: Font
        var identifier = ""
    }

    let title: Text
    var titleLines = 1
    let detail: Detail?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            title.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : titleLines)
            if let detail {
                Text(verbatim: detail.text)
                    .font(detail.font)
                    .foregroundStyle(.palette(.inkSecondary))
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .truncationMode(.head)
                    .accessibilityIdentifier(detail.identifier)
            }
        }
    }
}

/// 新增對話的資料夾瀏覽:一頁、原地換資料夾(點子資料夾、麵包屑都在同一頁),
/// 所以右上 ✓ 選定後只退一次、直接回到新增對話頁,不逐層彈回(#1554)。左上系統「<」離開瀏覽、不選。
private struct FolderPickerRoot: View {
    let model: NewChatModel
    @State private var picker: FolderPickerModel
    @Environment(\.dismiss) private var dismiss

    init(model: NewChatModel) {
        self.model = model
        _picker = State(wrappedValue: model.makeFolderPicker())
    }

    var body: some View {
        FolderPickerView(model: picker) { path in
            model.choose(path)
            dismiss()
        }
    }
}

/// 新增對話的資料夾瀏覽(行為規格 F3.3):只列子資料夾;錯誤與空資料夾分開顯示。
/// 路徑列(上一層與麵包屑)、資料夾列與檔案頁共用。
struct FolderPickerView: View {
    let model: FolderPickerModel
    /// 「加入專案」(#1712,原型乙案):標題固定,確認鈕「加入「X」」在清單最下面,新增資料夾在子資料夾下面。
    var addsProject = false
    let onChoose: (String) -> Void

    /// 當場新增的資料夾名稱(只有 `model.canCreateFolders`)。
    @State private var newFolderName = ""

    var body: some View {
        content
            .appPageContentWidth()
            .scrollDismissesKeyboard(.immediately) // 新增資料夾的欄位沒有「完成」:捲動就收起
            .navigationTitle(
                addsProject ? Text("Add Project") : model.title.map { Text(verbatim: $0) } ?? Text("Choose Folder"))
            .hidesCollapsedTitle()
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .safeAreaBar(edge: .top) {
                FolderPathBar(
                    crumbs: model.breadcrumbs, identifierPrefix: "folderPicker", isLoading: model.isLoading && model.state != .loading,
                    goUp: model.canGoUp ? { Task { await model.goUp() } } : nil
                ) { crumb in Task { await model.go(to: crumb) } }
            }
            // 完成動作在右上 ✓(同有確認動作的畫面;tab bar 保留著,所以不放在底部工具列,會與 tab bar 重疊)。
            .toolbar {
                if !addsProject {
                    ModalConfirmToolbar(title: "Use This Folder", identifier: "folderPicker.use", isEnabled: model.confirmablePath != nil) {
                        if let path = model.confirmablePath { onChoose(path) }
                    }
                }
            }
            .task { await model.load() }
    }

    private var addSection: some View {
        Section {
            Button {
                if let path = model.confirmablePath { onChoose(path) }
            } label: {
                Text("Add “\(model.title ?? "")”")
            }
            .primaryInlineButton()
            .frame(maxWidth: .infinity)
            .disabled(model.confirmablePath == nil)
            .accessibilityIdentifier("folderPicker.add")
            .listRowInsets(EdgeInsets())
            .clearRow()
        }
    }

    private var newFolderSection: some View {
        Section {
            HStack {
                TextField("New folder name", text: $newFolderName)
                    .inputFieldTint()
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("folderPicker.newName")
                Button("Add") {
                    let name = newFolderName
                    Task { if await model.createFolder(named: name) { newFolderName = "" } }
                }
                .listAction()
                .buttonStyle(.borderless)
                .disabled(!model.canCreateFolder(named: newFolderName))
                .accessibilityIdentifier("folderPicker.create")
            }
        } header: {
            Text("New Folder").foregroundStyle(.palette(.inkSecondary))
        } footer: {
            if let error = model.createFailure {
                ErrorLabel(error.text, area: "FolderPickerView", error: error.descriptor)
                    .accessibilityIdentifier("folderPicker.createError")
            }
        }
    }

    @ViewBuilder
    private func folderRow(_ name: String) -> some View {
        Button {
            Task { await model.open(name) }
        } label: {
            FolderEntryLabel(entry: FolderEntry(name: name, kind: .folder, size: 0))
        }
        .listAction()
        .accessibilityIdentifier("folderPicker.row.\(name)")
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            List {
                Group {
                    Section {
                        FolderLoadingRow(identifier: "folderPicker.loading")
                    }
                }
                .listRow()
            }
            .appGroupedList()
        case .failed(let message):
            ContentUnavailableView {
                Label("Can’t Open Folder", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message.text)
            } actions: {
                Button("Try Again") { Task { await model.load() } }
                    .primaryInlineButton()
                    .accessibilityIdentifier("folderPicker.retry")
            }
            .emptyStateLabels()
            .accessibilityIdentifier("folderPicker.error")
            .scrollableEmptyState()
        case .loaded(let listing):
            if listing.folders.isEmpty && !addsProject {
                ContentUnavailableView("No Folders", systemImage: "folder", description: Text("You can still use this folder."))
                    .emptyStateLabels()
                    .accessibilityIdentifier("folderPicker.empty")
                    .scrollableEmptyState()
            } else {
                List {
                    Group {
                        Section {
                            if listing.folders.isEmpty {
                                Text("This folder is empty.")
                                    .foregroundStyle(.palette(.inkSecondary))
                                    .accessibilityIdentifier("folderPicker.empty")
                            }
                            ForEach(listing.folders, id: \.self) { name in
                                folderRow(name)
                            }
                        } header: {
                            if addsProject, let title = model.title {
                                Text(verbatim: title).foregroundStyle(.palette(.inkSecondary))
                            }
                        }
                        if model.canCreateFolders { newFolderSection }
                        if addsProject { addSection }
                    }
                    .listRow()
                }
                .appGroupedList()
                .id(listing.path) // 換資料夾時從頂端開始
                .accessibilityIdentifier("folderPicker.list")
            }
        }
    }
}

/// 模型或推理強度的選擇頁:第一列「預設(值)」= 不指定、不送,其下是主機回報的清單;點了就選定並退回。
struct LaunchChoicePage: View {
    let title: LocalizedStringKey
    let defaultTitle: String?
    /// (值, 顯示名稱, 標註)
    let choices: [(String, String, String?)]
    @Binding var selection: String?
    let identifier: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Group {
                Section {
                    row(value: nil, name: defaultTitle.map { String(localized: "Default (\($0))") } ?? String(localized: "Default"), badge: nil)
                    ForEach(choices, id: \.0) { choice in
                        row(value: choice.0, name: choice.1, badge: choice.2)
                    }
                }
            }
            .listRow()
        }
        .appGroupedList()
        .navigationTitle(title)
        .hidesCollapsedTitle()
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .accessibilityIdentifier(identifier)
    }

    private func row(value: String?, name: String, badge: String?) -> some View {
        Button {
            selection = value
            dismiss()
        } label: {
            HStack {
                Text(verbatim: name)
                if let badge {
                    Text(verbatim: badge).font(.footnote).foregroundStyle(.palette(.inkSecondary))
                }
                Spacer(minLength: 8)
                // iconColor:exempt 勾選列尾的選中打勾
                if selection == value { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
        .listAction()
        .accessibilityAddTraits(selection == value ? .isSelected : [])
        .accessibilityIdentifier("\(identifier).\(value ?? "default")")
    }
}
