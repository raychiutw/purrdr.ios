/// 選單項目(#536):列的長按選單項目清單由這裡一處決定,
/// 畫面照清單排,免得 Tab 選單又混進 Workspace 層級的動作。
enum WorkspaceMenuEntry: Equatable {
    case openInNewWindow
    /// 「標成未讀」或「標成已讀」(#1721)。
    case readState
    case pin
    case mute
    /// 「在即時動態顯示」或「從即時動態移除」(#1228)。
    case liveActivity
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
    case tab(hasNewWindow: Bool, hasChats: Bool, hasTab: Bool, canStartChat: Bool = false, includesWorkspaceActions: Bool = false,
        hasLiveActivity: Bool = false, canMarkRead: Bool = false)
    /// 沒有 Workspace 與 Tab 的對話(其他來源):沒有版面圖、改名、關閉、在此新增聊天與即時動態。
    case tabless(hasNewWindow: Bool, hasChats: Bool, canMarkRead: Bool = false)

    var entries: [WorkspaceMenuEntry] {
        switch self {
        case .tabless(let hasNewWindow, let hasChats, let canMarkRead):
            return (hasNewWindow ? [.openInNewWindow] : []) + (canMarkRead ? [.readState] : []) + (hasChats ? [.pin, .mute] : [])
        case .tab(let hasNewWindow, let hasChats, let hasTab, let canStartChat, let includesWorkspaceActions, let hasLiveActivity, let canMarkRead):
            var result: [WorkspaceMenuEntry] = []
            if canStartChat { result.append(.newChatHere) }
            if hasNewWindow { result.append(.openInNewWindow) }
            if canMarkRead { result.append(.readState) }
            if hasChats { result += [.pin, .mute] }
            if hasLiveActivity { result.append(.liveActivity) }
            result.append(.showLayout)
            if hasTab { result += [.renameTab, .closeTab] }
            if includesWorkspaceActions { result += [.renameWorkspace, .newWorktree, .closeWorkspace] }
            return result
        }
    }
}
