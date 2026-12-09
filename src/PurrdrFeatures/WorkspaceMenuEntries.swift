/// 選單項目(#536):Tab 列長按選單與 Workspace 段落標題長按選單的項目清單由這裡一處決定,
/// 畫面照清單排,免得 Tab 選單又混進 Workspace 層級的動作。
enum WorkspaceMenuEntry: Equatable {
    case openInNewWindow
    case pin
    case mute
    case showLayout
    case renameTab
    case closeTab
    case newChatHere
    case renameWorkspace
    case newWorktree
    case closeWorkspace
}

enum WorkspaceMenuLevel {
    /// 單一列表(#1224)的列把原本 Workspace 標題上的動作搬進來:`canStartChat` 加「在此新增聊天」,`includesWorkspaceActions` 加改名、新 worktree、關閉 Workspace。
    case tab(hasNewWindow: Bool, hasChats: Bool, hasTab: Bool, canStartChat: Bool = false, includesWorkspaceActions: Bool = false)
    case workspace(canStartChat: Bool)

    var entries: [WorkspaceMenuEntry] {
        switch self {
        case .tab(let hasNewWindow, let hasChats, let hasTab, let canStartChat, let includesWorkspaceActions):
            var result: [WorkspaceMenuEntry] = []
            if canStartChat { result.append(.newChatHere) }
            if hasNewWindow { result.append(.openInNewWindow) }
            if hasChats { result += [.pin, .mute] }
            result.append(.showLayout)
            if hasTab { result += [.renameTab, .closeTab] }
            if includesWorkspaceActions { result += [.renameWorkspace, .newWorktree, .closeWorkspace] }
            return result
        case .workspace(let canStartChat):
            // 「在此新增聊天」(#537)只在這台主機支援時出現(HTTPS 主機服務要 0.15.0 起才有 tab.create)。
            return (canStartChat ? [.newChatHere] : []) + [.renameWorkspace, .showLayout, .newWorktree, .closeWorkspace]
        }
    }
}
