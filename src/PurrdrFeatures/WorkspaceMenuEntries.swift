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

/// 一列有哪些可做的事;長按選單的項目由它與列的種類決定。
struct WorkspaceMenuAvailability: Equatable {
    var newWindow = false
    var chats = false
    var tab = false
    var newChatHere = false
    var workspaceActions = false
    var liveActivity = false
    var readState = false
}

enum WorkspaceMenuLevel {
    /// 單一列表(#1224)的列把原本 Workspace 標題上的動作搬進來:`newChatHere` 加「在此新增聊天」,`workspaceActions` 加改名、新 worktree、關閉 Workspace。
    case tab(WorkspaceMenuAvailability)
    /// 沒有 Workspace 與 Tab 的對話(其他來源):沒有版面圖、改名、關閉、在此新增聊天與即時動態。
    case tabless(WorkspaceMenuAvailability)

    var entries: [WorkspaceMenuEntry] {
        switch self {
        case .tabless(let has):
            return (has.newWindow ? [.openInNewWindow] : []) + (has.readState ? [.readState] : []) + (has.chats ? [.pin, .mute] : [])
        case .tab(let has):
            var result: [WorkspaceMenuEntry] = []
            if has.newChatHere { result.append(.newChatHere) }
            if has.newWindow { result.append(.openInNewWindow) }
            if has.readState { result.append(.readState) }
            if has.chats { result += [.pin, .mute] }
            if has.liveActivity { result.append(.liveActivity) }
            result.append(.showLayout)
            if has.tab { result += [.renameTab, .closeTab] }
            if has.workspaceActions { result += [.renameWorkspace, .newWorktree, .closeWorkspace] }
            return result
        }
    }
}
