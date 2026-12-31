import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 聊天列表(#275、#501;#1224 起是單一列表,ADR-0032):所有主機的 Tab 排成一份列表,一列一個 Tab,主機與 Workspace 在列的第二行。
///
/// 點 Tab:只有一個 pane 直接開(以 `ChatRoute` 導覽，Agent 開對話、其他開 Pane 終端機，iPad 是對話欄選取);
/// 多個 pane 開那個 Tab 的版面圖選 Pane。長按選單含在此新增聊天、重新命名、關閉(Tab 與 Workspace)、版面圖、新 worktree。
struct SpacesSectionsContent: View {
    /// 最上面的「已釘選」組(#1226):沒有釘選時是空的、整組不畫。
    var pinned: [SpacesTab] = []
    /// 聊天還是 Bot 分頁(#1739)。
    var kind = ChatListKind.chats
    let model: MergedAgentListModel
    let presentation: WorkspacePresentation
    /// 把 Tab 開在新視窗(支援多視窗時才有)。
    var openInNewWindow: ((PaneWindow.Kind, ChatRoute, String) -> Void)?
    /// 標題選單的「在此新增聊天」(#537)。
    var newChatInWorkspace: ((HostSelection, String) -> Void)?
    var canNewChatInWorkspace: ((HostSelection) -> Bool)?
    @Environment(\.pushesChatsByPath) private var pushesByPath
    @Environment(\.usesSidebarSelection) private var usesSelection
    /// 滿 3 筆時要加入第 4 筆:等使用者挑一筆換掉(#1228)。
    @State private var replacingLiveActivity: SpacesTab?

    var body: some View {
        if model.liveActivity.showsHint {
            LiveActivityHintSection(selection: model.liveActivity)
        }
        if !pinned.isEmpty {
            pinnedSection
        }
        // 單一列表(#1224、ADR-0032):沒有 Workspace 或主機的段落標題,一筆聊天就是一個 Tab;
        // 原本標題上的「在此新增聊天、重新命名、關閉」在列的長按選單。
        // 已釘選的列在最上面的「已釘選」組,這裡不重複列。
        Section {
            ForEach(model.chatRows(in: kind)) { tab in
                actionableRow(tab, justNow: tab.id == model.justNowTabID(in: kind))
            }
        }
        // confirmationDialog:anchor 從列的長按選單觸發,沒有單一的按鈕可掛,掛在列表區塊(iOS 26 是置中的 popover)
        .confirmationDialog(
            "Live Activity Is Full", isPresented: Binding(get: { replacingLiveActivity != nil }, set: { if !$0 { replacingLiveActivity = nil } }),
            titleVisibility: .visible, presenting: replacingLiveActivity
        ) { tab in
            // 同步呼叫(不經 Task):對話框在按鈕動作之後才收掉狀態(#1002)。
            ForEach(model.liveActivity.activeChoices, id: \.self) { old in
                Button(old.title) { model.liveActivity.replace(old, with: Self.liveActivityChoice(for: tab)) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { tab in
            Text("Choose a chat to replace with “\(tab.title)”.")
        }
    }

    static func liveActivityChoice(for tab: SpacesTab) -> LiveActivityChoice {
        LiveActivityChoice(host: tab.host.storedValue, tab: tab.key, title: tab.title)
    }

    /// 長按選單的「即時動態」項目:只有有 Agent 聊天的 Tab 才有(終端機沒有狀態可顯示)。
    private func liveActivityAction(_ tab: SpacesTab) -> LiveActivityTabAction? {
        guard tab.agent != nil, !tab.isStandalone else { return nil }
        return LiveActivityTabAction(
            selection: model.liveActivity, choice: Self.liveActivityChoice(for: tab), requestReplace: { replacingLiveActivity = tab })
    }

    /// 一列加上長按選單與左滑動作(釘選與一般列共用)。
    /// Workspace 資訊取自 Tab 自己(投影時填入),所以不受主機篩選影響。
    private func actionableRow(_ tab: SpacesTab, justNow: Bool = false) -> some View {
        let host = tab.host
        // 沒有 Workspace 的對話(`workspaceID` 為 `nil`):只有新視窗、釘選與靜音。
        let workspaceID = tab.location?.workspaceID
        let workspace = tab.location?.workspace ?? ""
        return tabRow(tab, host: host, justNow: justNow)
            .workspaceActionsMenu(
                workspaceID.map { WorkspaceTarget(workspaceID: $0, label: workspace, snapshot: model.snapshot(for: host)) },
                tab: workspaceID.flatMap { _ in TabTarget(tabID: tab.key, snapshot: model.snapshot(for: host), workspaceLabel: workspace) },
                host: host, snapshot: model.snapshot(for: host), presentation: presentation,
                menu: TabMenuActions(
                    chats: TabChatActions(actions: model.actions(for: host), sessionIDs: tab.chatSessionIDs),
                    openInNewWindow: newWindowAction(tab, host: host),
                    newChatHere: workspaceID.flatMap { newChatHere(host: host, workspaceID: $0) },
                    liveActivity: liveActivityAction(tab), readState: readStateAction(tab)),
                actions: model.actions(for: host), includesWorkspaceActions: true)
            .accessibilityIdentifier("spaces.tab.\(tab.id)")
    }

    /// 沒有聊天(只有終端機、或 Agent 沒有 session)的列不能標(#1721)。
    private func readStateAction(_ tab: SpacesTab) -> ReadStateAction? {
        guard !tab.chatSessionIDs.isEmpty else { return nil }
        let isUnread = model.isUnread(tab)
        return ReadStateAction(isUnread: isUnread) { isUnread ? model.markRead(tab) : model.markUnread(tab) }
    }

    /// 最上面的「已釘選」組(#1226、ADR-0032):不受主機篩選與排序影響,依釘選順序;列在自己的主機與 Workspace 之下操作。
    private var pinnedSection: some View {
        Section {
            ForEach(pinned) { tab in
                actionableRow(tab, justNow: tab.id == model.justNowTabID(in: kind))
            }
        } header: {
            Text("Pinned")
                .accessibilityIdentifier("pinned.header")
        }
    }


    /// 這台主機支援時,標題選單的「在此新增聊天」動作。
    private func newChatHere(host: HostSelection, workspaceID: String) -> (() -> Void)? {
        guard let newChatInWorkspace, canNewChatInWorkspace?(host) == true else { return nil }
        return { newChatInWorkspace(host, workspaceID) }
    }

    private func newWindowAction(_ tab: SpacesTab, host: HostSelection) -> (() -> Void)? {
        guard let openInNewWindow, let opening = tab.newWindowOpening else { return nil }
        return { openInNewWindow(opening.isTerminal ? .terminal : .chat, ChatRoute(host: host, paneID: opening.paneID), opening.title) }
    }

    private func chatRow(_ tab: SpacesTab, justNow: Bool) -> some View {
        ChatRowView(content: ChatRowContent(tab: tab, hasUnseenActivity: model.chatSeen.hasUnseenActivity(tab), query: model[queryIn: kind]),
            justNowText: justNow ? JustNowLabel.text : nil)
    }

    @ViewBuilder
    private func tabRow(_ tab: SpacesTab, host: HostSelection, justNow: Bool = false) -> some View {
        switch tab.target {
        case .pane(let route):
            // 窄視窗的堆疊以路徑推入(`ChatsDestination`);寬視窗的列是 List 的選取(`ChatRoute`,對話顯示在對話欄)。
            Group {
                if pushesByPath {
                    NavigationLink(value: ChatsDestination.chat(route)) { chatRow(tab, justNow: justNow) }
                } else if usesSelection {
                    NavigationLink(value: SidebarSelection.chat(route)) { chatRow(tab, justNow: justNow) }
                } else {
                    NavigationLink(value: route) { chatRow(tab, justNow: justNow) }
                }
            }
            .listRowInsets(ChatRowView.rowInsets)
            .accessibilityLabel(Text(verbatim: ChatRowView.accessibilityText(tab, justNow: justNow, hasUnseenActivity: model.chatSeen.hasUnseenActivity(tab))))
            .selectionFill(for: route)
        case .layout(let workspaceID, let tabID):
            // 多 Pane 的 Tab:點列往右 push 版面圖頁(#619、#641):系統 NavigationLink,列尾的 > 由系統給。
            let layoutRoute = SpacesLayoutRoute(host: host, workspaceID: workspaceID, tabID: tabID, title: tab.title)
            Group {
                if usesSelection {
                    // 寬視窗:版面圖是列表欄的系統選取,顯示在對話欄。
                    NavigationLink(value: SidebarSelection.layout(layoutRoute)) { chatRow(tab, justNow: justNow) }
                } else {
                    NavigationLink(value: ChatsDestination.layout(layoutRoute)) { chatRow(tab, justNow: justNow) }
                }
            }
            .listRowInsets(ChatRowView.rowInsets)
            .accessibilityLabel(Text(verbatim: ChatRowView.accessibilityText(tab, justNow: justNow, hasUnseenActivity: model.chatSeen.hasUnseenActivity(tab))))
            .accessibilityHint(Text("Shows this tab’s layout."))
        }
    }
}

/// Agent 種類頭像：圓角方塊，白色字母。種類由列的 VoiceOver 句子念(`AgentStatusAvatar` 整個隱藏)。
struct AgentKindAvatar: View {
    let kind: AgentID
    static let baseSide: CGFloat = 36
    // 方塊隨字級放大但有上限(#314、使用者決定);字母用實際字級(固定字級的字母會被稽核判為 Dynamic Type 不支援)。
    private let size: AvatarBox.Size

    /// `compact` 是對話裡每輪開頭的小頭像(#351,20pt);`size: .row` 是聊天列的頭像(#502)。
    init(kind: AgentID, compact: Bool = false) {
        self.init(kind: kind, size: compact ? .compact : .regular)
    }

    /// 頭像裡的字;`nil` 用 Agent 種類的字母(對話標題的小頭像)。
    private let initials: String?

    init(kind: AgentID, size: AvatarBox.Size, initials: String? = nil) {
        self.kind = kind
        self.size = size
        self.initials = initials
    }

    var body: some View {
        let style = AgentKindAvatarStyle(kind: kind)
        AvatarBox(fill: style.fill.color, size: size)
            .dynamicTypeSize(...AgentStatusAvatar.largestTypeSize)
            .overlay {
                Text(verbatim: initials ?? style.letter)
                    .font(letterFont)
                    .foregroundStyle(style.fill.textColor)
            }
    }

    private var letterFont: Font {
        switch size {
        case .compact: .caption2.bold()
        case .regular: .subheadline.bold()
        case .row: .subheadline.bold()
        }
    }
}

/// 持有 Pane 終端機 model 的容器:navigationDestination 或視窗的內容可能被重建，model 只在第一次建立。
struct PaneTerminalScreen: View {
    private let make: @MainActor () -> PaneTerminalModel
    /// 父層重算不再建立(#1715,見 `Once`)。
    @State private var model = Once<PaneTerminalModel>()

    init(model: @autoclosure @escaping @MainActor () -> PaneTerminalModel) {
        make = model
    }

    var body: some View {
        #if canImport(UIKit)
        PaneTerminalView(model: model { make() })
        #else
        EmptyView()
        #endif
    }
}
