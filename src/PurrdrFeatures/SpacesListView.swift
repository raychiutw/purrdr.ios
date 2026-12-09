import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 聊天列表(#275、#501;#1224 起是單一列表,ADR-0032):所有主機的 Tab 排成一份列表,一列一個 Tab,主機與 Workspace 在列的第二行。
///
/// 點 Tab:只有一個 pane 直接開(以 `ChatRoute` 導覽，Agent 開對話、其他開 Pane 終端機，iPad 是對話欄選取);
/// 多個 pane 開那個 Tab 的版面圖選 Pane。長按選單含在此新增聊天、重新命名、關閉(Tab 與 Workspace)、版面圖、新 worktree。
struct SpacesSectionsContent: View {
    /// 列表最上面的「需要你」段落(#531);沒有時 `nil`。
    var needsYou: NeedsYouSection?
    let sections: [SpacesSection]
    let model: MergedAgentListModel
    let presentation: WorkspacePresentation
    /// 把 Tab 開在新視窗(支援多視窗時才有)。
    var openInNewWindow: ((PaneWindow.Kind, ChatRoute, String) -> Void)?
    /// 標題選單的「在此新增聊天」(#537)。
    var newChatInWorkspace: ((HostSelection, String) -> Void)?
    var canNewChatInWorkspace: ((HostSelection) -> Bool)?
    @Environment(\.pushesChatsByPath) private var pushesByPath
    @Environment(\.usesSidebarSelection) private var usesSelection

    var body: some View {
        if let needsYou {
            needsYouSection(needsYou)
        }
        // 單一列表(#1224、ADR-0032):沒有 Workspace 或主機的段落標題,一筆聊天就是一個 Tab;
        // 原本標題上的「在此新增聊天、重新命名、關閉」在列的長按選單。
        Section {
            ForEach(sortedRows, id: \.1.id) { section, tab in
                tabRow(tab, host: section.host)
                    .workspaceActionsMenu(
                        workspaceTarget(section),
                        tab: TabTarget(tabID: tab.key, snapshot: model.snapshot(for: section.host), workspaceLabel: section.workspace),
                        host: section.host, snapshot: model.snapshot(for: section.host), presentation: presentation,
                        chats: TabChatActions(actions: model.actions(for: section.host), sessionIDs: tab.chatSessionIDs),
                        openInNewWindow: newWindowAction(tab, host: section.host),
                        actions: model.actions(for: section.host),
                        newChatHere: newChatHere(section), includesWorkspaceActions: true)
                    .accessibilityIdentifier("spaces.tab.\(tab.id)")
            }
        }
    }

    /// 依聊天排序(#1225)排好的 (段落, Tab);段落只用來找 Workspace 操作。
    private var sortedRows: [(SpacesSection, SpacesTab)] {
        let pairs = sections.flatMap { section in section.tabs.map { (section, $0) } }
        let sectionByTab = Dictionary(pairs.map { ($0.1.id, $0.0) }, uniquingKeysWith: { first, _ in first })
        return ChatSort.ordered(pairs.map(\.1), by: model.chatSort).compactMap { tab in sectionByTab[tab.id].map { ($0, tab) } }
    }

    /// 最上面的「需要你」段落(#531):點了開那個聊天(顏色只上在標題的符號,不上整列底色,DESIGN.md);最新轉變的一列尾端標「剛剛」。這些列同時留在原本的段落。
    private func needsYouSection(_ needsYou: NeedsYouSection) -> some View {
        Section {
            ForEach(needsYou.rows) { row in
                tabRow(row.tab, host: row.tab.host, justNow: row.isJustNow)
                    .accessibilityIdentifier("needsYou.tab.\(row.tab.id)")
            }
        } header: {
            NeedsYouSectionHeader(count: needsYou.rows.count)
        }
    }

    /// 這台主機支援時,標題選單的「在此新增聊天」動作。
    private func newChatHere(_ section: SpacesSection) -> (() -> Void)? {
        guard let newChatInWorkspace, canNewChatInWorkspace?(section.host) == true else { return nil }
        return { newChatInWorkspace(section.host, section.workspaceID) }
    }

    private func newWindowAction(_ tab: SpacesTab, host: HostSelection) -> (() -> Void)? {
        guard let openInNewWindow, let opening = tab.newWindowOpening else { return nil }
        return { openInNewWindow(opening.isTerminal ? .terminal : .chat, ChatRoute(host: host, paneID: opening.paneID), opening.title) }
    }

    private func workspaceTarget(_ section: SpacesSection) -> WorkspaceTarget {
        WorkspaceTarget(workspaceID: section.workspaceID, label: section.workspace, snapshot: model.snapshot(for: section.host))
    }

    private func chatRow(_ tab: SpacesTab, justNow: Bool) -> some View {
        ChatRowView(content: ChatRowContent(tab: tab), justNowText: justNow ? NeedsYouSection.justNowText : nil)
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
            .accessibilityLabel(Text(verbatim: ChatRowView.accessibilityText(tab, justNow: justNow)))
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
            .accessibilityLabel(Text(verbatim: ChatRowView.accessibilityText(tab, justNow: justNow)))
            .accessibilityHint(Text("Shows this tab’s layout."))
        }
    }
}

/// 「需要你」段落標題(#531):橙色 `!` 符號與「N 個聊天需要你」(標為 header,VoiceOver 念得到)。
private struct NeedsYouSectionHeader: View {
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.orange).accessibilityHidden(true)
            Text(verbatim: NeedsYouSection.title(count: count))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline.weight(.semibold))
        .dynamicTypeSize(...AgentStatusAvatar.largestTypeSize)
        .foregroundStyle(Color.secondaryText)
        .textCase(nil)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("needsYou.section")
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

    init(kind: AgentID, size: AvatarBox.Size) {
        self.kind = kind
        self.size = size
    }

    var body: some View {
        let style = AgentKindAvatarStyle(kind: kind)
        AvatarBox(fill: style.palette.color, size: size)
            .dynamicTypeSize(...AgentStatusAvatar.largestTypeSize)
            .overlay {
                Text(verbatim: style.letter)
                    .font(letterFont)
                    .foregroundStyle(.white)
            }
    }

    private var letterFont: Font {
        switch size {
        case .compact: .caption2.bold()
        case .regular: .subheadline.bold()
        case .row: .headline.bold()
        }
    }
}

/// 持有 Pane 終端機 model 的容器:navigationDestination 或視窗的內容可能被重建，model 只在第一次建立。
struct PaneTerminalScreen: View {
    @State private var model: PaneTerminalModel

    init(model: @autoclosure () -> PaneTerminalModel) {
        _model = State(wrappedValue: model())
    }

    var body: some View {
        #if canImport(UIKit)
        PaneTerminalView(model: model)
        #else
        EmptyView()
        #endif
    }
}
