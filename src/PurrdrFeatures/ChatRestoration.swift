import PurrdrAgentFeatures

/// 一個視窗「回到上次開著的聊天」的狀態(#1707),只由明確的事件推動。
///
/// **啟動階段**:從視窗建立到「app 第一次進背景」或「第一次導覽(換 tab、換聊天、開新增聊天)」為止,不靠計時。
/// 「聊天列表」連結(`purrdr://chats`)只在啟動階段收起剛還原的聊天;之後點它只是回聊天 tab。
@MainActor
struct ChatRestoration {
    private var isLaunching = true
    /// 使用者還沒自己導覽過、也沒有外部開啟的目的地,才能還原。
    private var canRestore = true
    /// 這個視窗還原、而且還開著的聊天。
    private var chat: ChatRoute?
    /// 測試接點:還原的聊天還在不在的確認;使用者離開這個聊天就取消。
    private(set) var check: Task<Void, Never>?

    /// 要不要還原 `candidate`;要就記下它,呼叫端接著選取它。
    mutating func restore(_ candidate: ChatRoute) -> Bool {
        guard canRestore else { return false }
        chat = candidate
        return true
    }

    mutating func checking(_ task: Task<Void, Never>) {
        check = task
    }

    /// 選取的聊天換了。換成剛還原的那個是還原本身,不算導覽。
    mutating func selectionChanged(to selected: ChatRoute?) {
        if selected != nil, selected == chat { return }
        navigated()
        chat = nil
        check?.cancel()
    }

    /// 換了 tab 或開了新增聊天。
    mutating func navigated() {
        canRestore = false
        isLaunching = false
    }

    /// 通知或連結開啟:它的目的地優先。回傳是否要收起剛還原的聊天(只有啟動階段的「聊天列表」連結)。
    mutating func openedExternally(wantsChatList: Bool) -> Bool {
        canRestore = false
        return wantsChatList && isLaunching && chat != nil
    }

    mutating func enteredBackground() {
        isLaunching = false
    }
}
