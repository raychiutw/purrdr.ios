import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 列表上要呈現的 workspace 操作畫面(sheet 與確認)。由列的滑動、context menu 設定，列表統一呈現。
@MainActor
@Observable
final class WorkspacePresentation {
    enum Sheet: Identifiable {
        case worktree(workspaceID: String, label: String)

        var id: String {
            switch self {
            case .worktree(let id, _): "worktree.\(id)"
            }
        }
    }

    struct CloseRequest {
        var workspaceID: String
        var label: String
        var sessionIDs: [String]
        /// 從哪一列的選單發出(單一列表,#1224:同一個 Workspace 有很多列,確認對話框只錨定在發出請求的那一列);沒有列(`anchorTabID` 為 `nil`)時對所有列都不顯示。
        var anchorTabID: String?
    }

    var sheet: Sheet?
    /// 選單「Show Layout」要推入的版面圖(#619):一次性的要求,presenter 轉成導覽路徑後清成 `nil`(#641)。
    var layoutRoute: SpacesLayoutRoute?
    /// 重新命名提示框(#456):Workspace 與 Tab 共用,系統帶輸入框的 alert。
    var renameRequest: RenameRequest?
    /// 提示框裡的輸入;失敗後重新呈現時保留。
    var renameText = ""
    /// 上一次送出失敗的原因(重新呈現的提示框顯示)。
    var renameFailure: String?
    var closeRequest: CloseRequest?
    /// 關閉 Tab 的確認(#534)。
    var closeTabRequest: TabTarget?
    /// 操作的是哪台主機(多主機合併列表，#39)。列設定 sheet 或確認時一併設定。
    var host: HostSelection = .demo
    /// 版面圖裡點選的 Pane:先記下、返回上一頁之後才開(不能在返回的同一刻 push,行為規格 F4)。
    var chosenTarget: PaneOpenTarget?
}

/// 重新命名的對象:Workspace 或 Tab,與目前名稱。
struct RenameRequest: Equatable {
    enum Kind: Equatable {
        case workspace(id: String)
        /// Tab 所在的 Workspace 名稱用在說明文字。
        case tab(id: String, workspaceLabel: String)
    }

    var kind: Kind
    var original: String
}

/// 一個 Tab 的操作對象:id 與目前名稱(herdr 沒有名稱時是順序號)。
struct TabTarget {
    var tabID: String
    var label: String
    var workspaceLabel: String
    /// 這個 Tab 底下所有 Agent 的 session(關閉時一併清掉本機偏好)。
    var sessionIDs: [String]
    /// 是所屬 Workspace 唯一的 Tab。
    var isLastInWorkspace: Bool

    init?(tabID: String?, snapshot: HostSnapshot?, workspaceLabel: String) {
        guard let tabID, let snapshot, let tab = snapshot.tabs.first(where: { $0.id == tabID }) else { return nil }
        self.tabID = tabID
        label = tab.label ?? String(tab.number)
        self.workspaceLabel = workspaceLabel
        sessionIDs = snapshot.agents.filter { $0.tabID == tabID }.compactMap(\.sessionID)
        isLastInWorkspace = !snapshot.tabs.contains { $0.workspaceID == tab.workspaceID && $0.id != tabID }
    }
}

/// 一個 workspace 的操作對象：id、名稱與它所有 Agent 的 session(關閉時一併清掉本機偏好)。
struct WorkspaceTarget {
    var workspaceID: String
    var label: String
    var sessionIDs: [String]

    init(workspaceID: String, label: String, snapshot: HostSnapshot?) {
        self.workspaceID = workspaceID
        self.label = label
        sessionIDs = snapshot?.agents.filter { $0.workspaceID == workspaceID }.compactMap(\.sessionID) ?? []
    }
}

/// Tab 列長按選單的「即時動態」項目(#1228、ADR-0032):已選就移除;沒選且還沒滿 3 筆就加入;滿了交給畫面請使用者挑一筆換掉。
@MainActor
struct LiveActivityTabAction {
    let selection: LiveActivitySelection
    let choice: LiveActivityChoice
    /// 已滿 3 筆時呼叫(畫面開「換掉哪一筆」的選擇)。
    let requestReplace: () -> Void

    var isChosen: Bool { selection.contains(host: choice.host, tab: choice.tab) }
    /// 這台主機還沒開啟通知:後台無法更新它的卡片,選不進即時動態。
    var needsNotifications: Bool { !isChosen && !selection.isHostEligible(choice.host) }

    func toggle() {
        if isChosen {
            selection.remove(choice)
        } else if selection.add(choice) == .full {
            requestReplace()
        }
    }
}

/// Tab 列長按選單的釘選與靜音:這個 Tab 底下所有 Agent 的 session 與該主機的操作 model。
struct TabChatActions {
    var actions: WorkspaceActionsModel
    var sessionIDs: [String]

    init?(actions: WorkspaceActionsModel?, sessionIDs: [String]) {
        guard let actions, !sessionIDs.isEmpty else { return nil }
        self.actions = actions
        self.sessionIDs = sessionIDs
    }
}

/// Tab 列長按選單的「標成未讀／已讀」(#1721)。
@MainActor
struct ReadStateAction {
    let isUnread: Bool
    let toggle: () -> Void
}

/// Tab 列長按選單裡、由列自己帶進來的動作;沒有的就是 `nil`。
@MainActor
struct TabMenuActions {
    var chats: TabChatActions?
    var openInNewWindow: (() -> Void)?
    var newChatHere: (() -> Void)?
    var liveActivity: LiveActivityTabAction?
    var readState: ReadStateAction?

    func availability(hasTab: Bool, includesWorkspaceActions: Bool) -> WorkspaceMenuAvailability {
        WorkspaceMenuAvailability(
            newWindow: openInNewWindow != nil, chats: chats != nil, tab: hasTab, newChatHere: newChatHere != nil,
            workspaceActions: includesWorkspaceActions, liveActivity: liveActivity != nil, readState: readState != nil)
    }
}

/// 一個 workspace 在列表裡的身分：列的操作需要的值。
struct WorkspaceRowContext {
    var agent: Agent
    var workspace: WorkspaceTarget
    /// Agent 所在的 Tab(snapshot 沒有它時為 nil)。
    var tab: TabTarget?

    init?(paneID: String, snapshot: HostSnapshot?) {
        guard let snapshot, let agent = snapshot.agents.first(where: { $0.paneID == paneID }), let workspaceID = agent.workspaceID
        else { return nil }
        self.agent = agent
        let label = snapshot.workspaces.first { $0.id == workspaceID }?.label ?? workspaceID
        workspace = WorkspaceTarget(workspaceID: workspaceID, label: label, snapshot: snapshot)
        tab = TabTarget(tabID: agent.tabID, snapshot: snapshot, workspaceLabel: label)
    }
}

extension View {
    /// Spaces 檢視 Tab 列的 context menu(#275、#491 補回釘選與靜音):最前面是「在新視窗開啟」(支援多視窗時)與釘選、靜音,
    /// 接著版面圖，其餘同列的 workspace 動作。
    ///
    /// Tab 可能有多個 Agent:釘選與靜音作用在底下所有 Agent 的聊天(`sessionIDs`,沒有 session 時不顯示)。
    /// 改名改的是這個 Tab;Workspace 的改名、關閉等在同一個選單(單一列表沒有段落標題,#1224)。`tab` 為 nil(沒有 Tab 的 pane)時沒有改名項目。
    func workspaceActionsMenu(
        _ target: WorkspaceTarget?, tab: TabTarget?, host: HostSelection, snapshot: HostSnapshot?, presentation: WorkspacePresentation,
        menu: TabMenuActions = TabMenuActions(), actions: WorkspaceActionsModel? = nil, includesWorkspaceActions: Bool = false
    ) -> some View {
        modifier(CloseTabDialog(presentation: presentation, tab: tab, actions: actions))
        .modifier(CloseWorkspaceDialog(presentation: presentation, target: target, anchorTabID: tab?.tabID, actions: actions))
        .contextMenu {
            let isReadOnly = actions?.isReadOnly ?? false
            let buttons = WorkspaceButtons(
                target: target, host: host, snapshot: snapshot, presentation: presentation, isReadOnly: isReadOnly, anchorTabID: tab?.tabID)
            // 沒有 Workspace(`target` 為 `nil`)的對話只有新視窗、標成已讀、釘選與靜音。
            let availability = menu.availability(hasTab: tab != nil, includesWorkspaceActions: includesWorkspaceActions)
            let level = target == nil ? WorkspaceMenuLevel.tabless(availability) : .tab(availability)
            // 項目由 `WorkspaceMenuLevel` 一處決定(#536);「版面圖」前的分隔線只在前面有新視窗、標成已讀或釘選靜音時出現。
            ForEach(level.entries, id: \.self) { entry in
                if entry == .showLayout, availability.newWindow || availability.chats || availability.readState { Divider() }
                if entry == .renameWorkspace { Divider() }
                buttons.view(for: entry, tab: tab, menu: menu)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            // 左滑釘選與取消(#1226);沒有聊天(只有終端機)的 Tab 不能釘。
            if let chats = menu.chats, !chats.sessionIDs.isEmpty {
                let pinned = chats.actions.arePinned(sessionIDs: chats.sessionIDs)
                Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
                    chats.actions.togglePin(sessionIDs: chats.sessionIDs)
                }
                .tint(AccentFillStyle())
                .accessibilityIdentifier("swipe.pin")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if let tab {
                WorkspaceButtons(target: target, host: host, snapshot: snapshot, presentation: presentation)
                    .closeTab(tab, inSwipe: true)
            }
        }
    }

    /// 呈現 workspace 操作的 sheet、確認與錯誤。`actions` 依主機取得該主機的操作;
    /// `onOpen` 在版面圖選了 Pane 且 sheet 關閉之後呼叫(帶主機)。
    func workspaceActionsPresentation(
        actions: @escaping (HostSelection) -> WorkspaceActionsModel?, snapshot: @escaping (HostSelection) -> HostSnapshot?,
        presentation: WorkspacePresentation, path: Binding<[ChatsDestination]>,
        showLayoutInDetail: ((SpacesLayoutRoute) -> Void)? = nil,
        chatDestination: @escaping (ChatRoute) -> AnyView, onOpen: @escaping (HostSelection, PaneOpenTarget) -> Void
    ) -> some View {
        modifier(WorkspaceActionsPresenter(
            resolve: actions, snapshot: snapshot, presentation: presentation, path: path, showLayoutInDetail: showLayoutInDetail, chatDestination: chatDestination,
            onOpen: onOpen))
    }
}

/// Agent 列與 Spaces 的 Tab 列共用的 workspace 動作按鈕。
@MainActor
private struct WorkspaceButtons {
    /// `nil` 是沒有 Workspace 的對話:Workspace 層級的按鈕不畫。
    let target: WorkspaceTarget?
    let host: HostSelection
    let snapshot: HostSnapshot?
    let presentation: WorkspacePresentation
    /// 唯讀裝置：改到主機的操作(改名、建立 worktree、關閉)停用。
    var isReadOnly = false
    /// 單一列表(#1224):發出「關閉 Workspace」的那一列(確認對話框錨定用)。
    var anchorTabID: String?

    /// 依選單項目(`WorkspaceMenuEntry`)給對應的按鈕。
    @ViewBuilder
    func view(for entry: WorkspaceMenuEntry, tab: TabTarget?, menu: TabMenuActions) -> some View {
        switch entry {
        case .openInNewWindow:
            if let openInNewWindow = menu.openInNewWindow {
                Button("Open in New Window", systemImage: "macwindow.badge.plus", action: openInNewWindow)
                    .accessibilityIdentifier("menu.openInNewWindow")
            }
        case .readState:
            if let readState = menu.readState {
                Button(
                    readState.isUnread ? "Mark as Read" : "Mark as Unread",
                    systemImage: readState.isUnread ? "message" : "message.badge", action: readState.toggle)
                    .accessibilityIdentifier("menu.readState")
            }
        case .pin:
            if let chats = menu.chats {
                let pinned = chats.actions.arePinned(sessionIDs: chats.sessionIDs)
                Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
                    chats.actions.togglePin(sessionIDs: chats.sessionIDs)
                }
                .accessibilityIdentifier("menu.pin")
            }
        case .mute:
            if let chats = menu.chats {
                let muted = chats.actions.areMuted(sessionIDs: chats.sessionIDs)
                Button(muted ? "Unmute" : "Mute", systemImage: muted ? "bell" : "bell.slash") {
                    chats.actions.toggleMute(sessionIDs: chats.sessionIDs)
                }
                .accessibilityIdentifier("menu.mute")
            }
        case .liveActivity:
            if let liveActivity = menu.liveActivity {
                if liveActivity.needsNotifications {
                    Button("Turn on notifications for this host first", systemImage: "bell.badge") {}
                        .disabled(true)
                        .accessibilityIdentifier("menu.liveActivity.needsNotifications")
                } else {
                    Button(
                        liveActivity.isChosen ? "Remove from Live Activity" : "Show in Live Activity",
                        systemImage: liveActivity.isChosen ? "rectangle.badge.minus" : "rectangle.badge.plus",
                        action: liveActivity.toggle)
                        .accessibilityIdentifier("menu.liveActivity")
                }
            }
        case .showLayout: showLayout()
        case .renameTab: if let tab { renameTab(tab, showsCurrent: false) }
        case .closeTab: if let tab { closeTab(tab) }
        case .newChatHere:
            if let newChatHere = menu.newChatHere {
                Button("New Chat Here", systemImage: "plus.bubble", action: newChatHere)
                    .accessibilityIdentifier("menu.newChatHere")
                    .disabled(isReadOnly)
            }
        case .renameWorkspace: renameWorkspace(showsCurrent: true)
        case .newWorktree: newWorktree()
        case .closeWorkspace: close(title: "Close Workspace…", role: .destructive)
        }
    }

    /// context menu 的「重新命名 Workspace…」;`showsCurrent` 時副標顯示目前名稱(#456)。
    func renameWorkspace(showsCurrent: Bool) -> some View {
        Button { askWorkspaceName() } label: {
            Text("Rename Workspace…")
            if showsCurrent, let target { Text("Current: \(target.label)") }
            Image(systemName: "pencil")
        }
        .accessibilityIdentifier("menu.renameWorkspace")
        .disabled(isReadOnly)
    }

    /// 「重新命名 Tab…」(#456)。
    func renameTab(_ tab: TabTarget, showsCurrent: Bool) -> some View {
        Button {
            presentation.host = host
            presentation.renameFailure = nil
            presentation.renameText = tab.label
            presentation.renameRequest = RenameRequest(
                kind: .tab(id: tab.tabID, workspaceLabel: tab.workspaceLabel), original: tab.label)
        } label: {
            Text("Rename Tab…")
            if showsCurrent { Text("Current: \(tab.label)") }
            Image(systemName: "pencil")
        }
        .accessibilityIdentifier("menu.renameTab")
        .disabled(isReadOnly)
    }

    /// 「關閉 Tab…」(#534):選單與左滑共用,先經確認。
    /// 左滑(`inSwipe`)時不標 destructive:List 的左滑按鈕標 destructive 會先自己刪掉那一列,
    /// 但這裡要等確認、主機真的關掉才少一列;中間任何一次列表更新都會讓 UICollectionView 列數對不上而中止 app(0.52.1)。
    /// 改用紅色外觀表示破壞性。選單裡維持 destructive(選單不會刪列)。
    func closeTab(_ tab: TabTarget, inSwipe: Bool = false) -> some View {
        Button("Close Tab…", systemImage: "xmark", role: inSwipe ? nil : .destructive) {
            presentation.host = host
            presentation.closeTabRequest = tab
        }
        .tint(inSwipe ? WhiteTextFill.badge.color : nil)
        .accessibilityIdentifier("menu.closeTab")
        .disabled(isReadOnly)
    }

    func askWorkspaceName() {
        guard let target else { return }
        presentation.host = host
        presentation.renameFailure = nil
        presentation.renameText = target.label
        presentation.renameRequest = RenameRequest(kind: .workspace(id: target.workspaceID), original: target.label)
    }

    func close(title: LocalizedStringKey, role: ButtonRole?) -> some View {
        Button(title, systemImage: "xmark.circle", role: role) {
            presentation.host = host
            guard let target else { return }
            presentation.closeRequest = .init(
                workspaceID: target.workspaceID, label: target.label, sessionIDs: target.sessionIDs, anchorTabID: anchorTabID)
        }
        .disabled(isReadOnly)
    }

    func showLayout() -> some View {
        Button("Show Layout", systemImage: "rectangle.split.3x1") {
            // 版面在推入當下取 snapshot,不即時更新(行為規格 F4)。
            guard let target else { return }
            presentation.host = host
            presentation.layoutRoute = SpacesLayoutRoute(host: host, workspaceID: target.workspaceID, tabID: nil, title: target.label)
        }
    }

    func newWorktree() -> some View {
        Button("New Worktree…", systemImage: "arrow.triangle.branch") {
            guard let target else { return }
            presentation.host = host
            presentation.sheet = .worktree(workspaceID: target.workspaceID, label: target.label)
        }
        .disabled(isReadOnly)
    }
}

private struct WorkspaceActionsPresenter: ViewModifier {
    let resolve: (HostSelection) -> WorkspaceActionsModel?
    let snapshot: (HostSelection) -> HostSnapshot?
    @Bindable var presentation: WorkspacePresentation
    @Binding var path: [ChatsDestination]
    /// 寬視窗:版面圖顯示在對話欄(列表欄的選取),不進路徑。
    let showLayoutInDetail: ((SpacesLayoutRoute) -> Void)?
    /// 路徑上聊天目的地的畫面(窄視窗才有聊天進路徑;寬視窗給空畫面)。
    let chatDestination: (ChatRoute) -> AnyView
    let onOpen: (HostSelection, PaneOpenTarget) -> Void

    /// 目前操作的主機的 Workspace 操作。
    private var actions: WorkspaceActionsModel? { resolve(presentation.host) }

    func body(content: Content) -> some View {
        content
            .sheet(item: $presentation.sheet, onDismiss: openChosenTarget) { sheet in
                if let actions { sheetContent(sheet, actions: actions).interruptionTask() }
            }
            // 整個聊天 tab 的堆疊只在這裡註冊一次目的地(#641):聊天與版面圖都以 `ChatsDestination` 進路徑。
            // Tab 列是 `NavigationLink(value:)`;選單的「Show Layout」設 `layoutRoute`,在這裡轉成路徑上的一筆。
            .navigationDestination(for: ChatsDestination.self) { destination in
                switch destination {
                case .chat(let route): chatDestination(route)
                case .layout(let route): layoutDestination(route)
                }
            }
            .onChange(of: presentation.layoutRoute) { _, route in
                guard let route else { return }
                presentation.layoutRoute = nil
                if let showLayoutInDetail { showLayoutInDetail(route) } else { path.append(.layout(route)) }
            }
            .alert(renameTitle, isPresented: renameShown, presenting: presentation.renameRequest) { request in
                TextField(renamePlaceholder(request), text: $presentation.renameText)
                    .inputFieldTint()
                    .autocorrectionDisabled()
                Button("Cancel", role: .cancel) {}
                Button("Rename") { submitRename(request) }
                    .disabled(!WorkspaceActionsModel.canRename(from: request.original, to: presentation.renameText))
            } message: { request in
                Text(renameMessage(request))
            }
            .alert(Text(verbatim: actions?.actionErrorTitle ?? ""), isPresented: errorShown, presenting: actions?.actionError) { _ in
                Button("OK", role: .cancel) {}
            } message: { failure in
                Text(failure.text)
            }
            .reportsErrorDisplay(actions?.actionError, area: "WorkspaceActions")
    }

    @ViewBuilder
    private func sheetContent(_ sheet: WorkspacePresentation.Sheet, actions: WorkspaceActionsModel) -> some View {
                switch sheet {
                case .worktree(let workspaceID, let label):
                    NewWorktreeSheet(actions: actions, workspaceID: workspaceID, workspaceLabel: label) { created in
                        presentation.chosenTarget = .terminal(paneID: created.rootPaneID)
                    }
                }
    }

    private func layoutDestination(_ route: SpacesLayoutRoute) -> some View {
        SpacesLayoutDestination(route: route, snapshot: snapshot(route.host)) { host, target in
            presentation.host = host
            presentation.chosenTarget = target
        }
        // 返回上一頁之後才開選到的 Pane(不能在返回的同一刻 push)。
        .onDisappear { openChosenTargetAfterPop() }
    }

    private func openChosenTargetAfterPop() {
        guard presentation.chosenTarget != nil else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            openChosenTarget()
        }
    }

    private var renameTitle: Text {
        switch presentation.renameRequest?.kind {
        case .tab?: Text("Rename Tab")
        default: Text("Rename Workspace")
        }
    }

    private func renamePlaceholder(_ request: RenameRequest) -> LocalizedStringKey {
        switch request.kind {
        case .tab: "Tab name"
        case .workspace: "Workspace name"
        }
    }

    /// 說明電腦上的 herdr 也會改;上一次失敗時前面加原因。
    private func renameMessage(_ request: RenameRequest) -> String {
        let note: String = switch request.kind {
        case .tab(_, let workspaceLabel):
            String(localized: "The tab in “\(workspaceLabel)”. herdr on the host will be renamed too.")
        case .workspace:
            String(localized: "herdr on the host will be renamed too.")
        }
        return [presentation.renameFailure, note].compactMap { $0 }.joined(separator: "\n")
    }

    /// 送出;失敗時以同樣的輸入重新呈現提示框並說明原因(系統 alert 按鈕一定會關閉,所以重新呈現)。
    private func submitRename(_ request: RenameRequest) {
        guard let actions else { return }
        let text = presentation.renameText
        Task {
            let renamed: Bool
            switch request.kind {
            case .workspace(let id): renamed = await actions.rename(workspaceID: id, to: text)
            case .tab(let id, _): renamed = await actions.renameTab(tabID: id, to: text)
            }
            if renamed {
                presentation.renameFailure = nil
            } else {
                presentation.renameFailure = actions.renameError
                presentation.renameText = text
                presentation.renameRequest = request
            }
        }
    }

    private var renameShown: Binding<Bool> {
        Binding { presentation.renameRequest != nil } set: { if !$0 { presentation.renameRequest = nil } }
    }

    private var errorShown: Binding<Bool> {
        Binding { actions?.actionError != nil } set: { if !$0 { actions?.actionError = nil } }
    }

    private func openChosenTarget() {
        guard let target = presentation.chosenTarget else { return }
        presentation.chosenTarget = nil
        onOpen(presentation.host, target)
    }
}

// MARK: - 建立 worktree

/// 從 workspace 所在的 repo 建立 git worktree 與分支，開成新的 workspace。
struct NewWorktreeSheet: View {
    let actions: WorkspaceActionsModel
    let workspaceID: String
    let workspaceLabel: String
    let onCreated: (CreatedWorkspace) -> Void
    @State private var branch = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var canCreate: Bool {
        !branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !actions.isWorking
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Branch", text: $branch)
                            .inputFieldTint()
                            .font(.purrdr(.inlineCode(of: .body)))
                            .focused($focused)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .submitLabel(.done)
                            .onSubmit(create)
                            .accessibilityIdentifier("workspace.worktree.branch")
                    } footer: {
                        Text("Creates a git worktree on a new branch from “\(workspaceLabel)” and opens it as its own workspace, so its files aren’t shared with other chats in the same repo.")
                            .foregroundStyle(.palette(.inkSecondary))
                    }
                    if let error = actions.worktreeError {
                        Section {
                            ErrorLabel(error.text, area: "WorkspaceActionsViews", error: error.descriptor)
                                .accessibilityIdentifier("workspace.worktree.error")
                        }
                    }
            
                }
                .listRow()
            }
            .appSheetList()
            .navigationTitle("New Worktree")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                SheetCloseToolbar()
                ModalConfirmToolbar(
                    title: actions.isWorking ? "Creating…" : "Create", identifier: "workspace.worktree.create",
                    isEnabled: canCreate, action: create)
            }
        }
        .appSheet(detents: [.medium, .large])
        .onAppear {
            actions.clearWorktreeError()
            focused = true
        }
    }

    private func create() {
        guard canCreate else { return }
        Task {
            if let created = await actions.createWorktree(from: workspaceID, branch: branch) {
                onCreated(created)
                dismiss()
            }
        }
    }
}

/// 關閉 Workspace 的確認(#625、#1224):掛在觸發的那一列上,錨定在那一列;同一個 Workspace 的其他列不顯示。
private struct CloseWorkspaceDialog: ViewModifier {
    @Bindable var presentation: WorkspacePresentation
    let target: WorkspaceTarget?
    /// 這個修飾符掛在哪一列(`nil` 表示沒有列);請求的 `anchorTabID` 相同才顯示。
    let anchorTabID: String?
    let actions: WorkspaceActionsModel?

    private func matches(_ request: WorkspacePresentation.CloseRequest?) -> Bool {
        request != nil && request?.workspaceID == target?.workspaceID && request?.anchorTabID == anchorTabID
    }

    func body(content: Content) -> some View {
        // confirmationDialog:anchor 由列的長按選單觸發,對話框錨定在那一列
        content.confirmationDialog(
            Text("Close “\(presentation.closeRequest?.label ?? "")”?"),
            isPresented: Binding(
                get: { matches(presentation.closeRequest) },
                set: { if !$0, matches(presentation.closeRequest) { presentation.closeRequest = nil } }),
            titleVisibility: .visible, presenting: presentation.closeRequest
        ) { request in
            Button("Close Workspace", role: .destructive) {
                Task { await actions?.close(workspaceID: request.workspaceID, sessionIDs: request.sessionIDs) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Everything running in this workspace will stop, including its agents. Chat history stays on the host.")
        }
    }
}

/// 關閉 Tab 的確認(#534、#625):掛在觸發的 Tab 列上,錨定在那一列。
private struct CloseTabDialog: ViewModifier {
    @Bindable var presentation: WorkspacePresentation
    let tab: TabTarget?
    let actions: WorkspaceActionsModel?

    func body(content: Content) -> some View {
        // confirmationDialog:anchor 由 Tab 列的長按選單或左滑觸發,對話框錨定在那一列
        content.confirmationDialog(
            Text("Close tab “\(presentation.closeTabRequest?.label ?? "")”?"),
            isPresented: Binding(
                get: { tab != nil && presentation.closeTabRequest?.tabID == tab?.tabID },
                set: { if !$0, presentation.closeTabRequest?.tabID == tab?.tabID { presentation.closeTabRequest = nil } }),
            titleVisibility: .visible, presenting: presentation.closeTabRequest
        ) { request in
            Button(request.isLastInWorkspace ? "Close Tab and Workspace" : "Close Tab", role: .destructive) {
                Task { await actions?.closeTab(tabID: request.tabID, sessionIDs: request.sessionIDs) }
            }
            .accessibilityIdentifier("closeTab.confirm")
            Button("Cancel", role: .cancel) {}
                .accessibilityIdentifier("closeTab.cancel")
        } message: { request in
            if request.isLastInWorkspace {
                Text("This is the last tab in “\(request.workspaceLabel)”, so the workspace closes too. Everything running in it will stop, including its agents. Chat history stays on the host.")
            } else {
                Text("Everything running in this tab will stop, including its agents. Chat history stays on the host.")
            }
        }
    }
}
