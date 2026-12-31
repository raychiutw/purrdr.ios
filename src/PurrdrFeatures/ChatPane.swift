import Foundation
import Observation
import PurrdrAgentFeatures
import PurrdrCore

/// 一個聊天分頁(聊天或 Bot,#1739)開著什麼:選取、推入的路徑、新增頁。兩個分頁各一份,切 tab 不互相蓋掉。
///
/// 開哪個聊天落在哪個分頁由 `TopNavigationModel` 決定(`openChat`);畫面只拿自己分頁的這一份。
@MainActor
@Observable
package final class ChatPane {
    package let kind: ChatListKind
    @ObservationIgnored private weak var navigation: TopNavigationModel?

    init(kind: ChatListKind, navigation: TopNavigationModel) {
        self.kind = kind
        self.navigation = navigation
    }

    /// 對話欄顯示的 Agent(主機 + pane id,#39)。iPhone 與窄視窗時是推入的對話。
    package var selectedChat: ChatRoute? {
        // 一次只有一個詳細(行為規格 F20):換聊天時，前一個聊天推入的終端機收起。
        didSet {
            if selectedChat != oldValue {
                openedTerminal = nil
                navigation?.chatSelectionChanged(from: oldValue, to: selectedChat)
            }
            if selectedChat != nil, selectedLayout != nil { selectedLayout = nil }
            reconcilePathWithSelection()
        }
    }

    /// 寬視窗對話欄顯示的版面圖(列表欄選了多 Pane 的 Tab,系統選取,不是推入);與 `selectedChat` 互斥。
    var selectedLayout: SpacesLayoutRoute? {
        didSet {
            if selectedLayout != nil { navigation?.paneNavigated() }
            if selectedLayout != nil, selectedChat != nil { selectedChat = nil }
        }
    }

    /// 使用者在列表欄再點開著的聊天的次數。
    package private(set) var reselections = 0

    /// 寬視窗列表欄選取的內容(聊天或版面圖)。
    var sidebarSelection: SidebarSelection? {
        get {
            if let selectedChat { return .chat(selectedChat) }
            if let selectedLayout { return .layout(selectedLayout) }
            return nil
        }
        set {
            switch newValue {
            case .chat(let route):
                // 再點一次開著的那一列:選取沒變,但使用者又打開了它(#1721)。
                if route == selectedChat { reselections += 1 }
                selectedChat = route
            case .layout(let route): selectedLayout = route
            case nil: selectedChat = nil; selectedLayout = nil
            }
        }
    }

    /// 這個分頁導覽堆疊的路徑(#641):窄視窗是 `NavigationStack(path:)` 的路徑(聊天、版面圖);寬視窗只放列表欄推入的版面圖。
    /// 列的 `NavigationLink(value:)`、選單的「Show Layout」、返回都改這一個陣列,不再混用 `navigationDestination(item:)`。
    package var chatsPath: [ChatsDestination] = [] {
        didSet {
            guard chatsPath != oldValue else { return }
            // 路徑上的聊天跟著 `selectedChat` 走(還原時也會放進來);版面圖才是另外的導覽。
            if chatsPath.contains(where: { $0.chatRoute == nil }) { navigation?.paneNavigated() }
            chatsPathChanged()
        }
    }

    /// 聊天是不是放進 `chatsPath` 推入(窄視窗 `true`;寬視窗聊天是列表欄的選取,路徑只放版面圖)。由畫面依 size class 設定。
    /// 為真時路徑與選取由 model 維持一致(#685):路徑上最後一個聊天就是選取的聊天(返回時清成 `nil`);
    /// 外部設定選取(推播、新增聊天、橫幅、版面圖選 Pane)時把聊天放進路徑。
    package var pushesChatsOnPath = false {
        didSet { if pushesChatsOnPath != oldValue { reconcilePathWithSelection() } }
    }

    private func chatsPathChanged() {
        guard pushesChatsOnPath else { return }
        let chat = chatsPath.last(where: { $0.chatRoute != nil })?.chatRoute
        if selectedChat != chat { selectedChat = chat }
    }

    /// 已經有聊天在路徑上時換聊天(橫幅、版面圖選 Pane)不動路徑,頁面自己換內容(`CompactChatPage`)。
    private func reconcilePathWithSelection() {
        guard pushesChatsOnPath else { return }
        let hasChat = chatsPath.contains { $0.chatRoute != nil }
        switch (selectedChat, hasChat) {
        case (nil, true): chatsPath = chatsPath.filter { $0.chatRoute == nil }
        case (let chat?, false): chatsPath.append(.chat(chat))
        default: break
        }
    }

    /// 開聊天:可能在另一個分頁(Bot 與一般聊天分開),由導覽決定落在哪。
    package func openChat(_ route: ChatRoute) {
        navigation?.openChat(route)
    }

    /// 返回:窄視窗從路徑退一層(選取跟著對齊);寬視窗清掉對話欄的選取。
    package func back() {
        if pushesChatsOnPath, !chatsPath.isEmpty {
            chatsPath.removeLast()
        } else {
            selectedChat = nil
            selectedLayout = nil
        }
    }

    package func openAddHost() {
        navigation?.openAddHost()
    }

    package func openToolSetup(_ tool: HostADEs.Tool, of id: UUID) {
        navigation?.openToolSetup(tool, of: id)
    }

    package func continueSetup(_ next: HostADEs.NextStep?, of id: UUID) {
        navigation?.continueSetup(next, of: id)
    }

    /// 回到列表:清掉開著的聊天與新增頁。
    func clear() {
        chatsPath = []
        selectedChat = nil
        isNewChatOpen = false
    }

    /// 這個視窗已經回報給列表「開著」的聊天。列表的 `onChange(initial: true)` 在堆疊重建、路徑變動時會再觸發一次,
    /// 所以開著與離開的計次以這裡為準,同一個聊天只計一次(#641:否則返回後聊天被當成還開著,「需要你」段落少一列)。
    private var reportedChat: ChatRoute?

    /// 把選取的聊天回報給列表(冪等):換了才記上一個離開、新的出現。
    package func reportVisibleChat(_ chat: ChatRoute?, to list: MergedAgentListModel) {
        guard chat != reportedChat else { return }
        if let reportedChat { list.chatDisappeared(reportedChat) }
        if let chat { list.chatAppeared(chat) }
        reportedChat = chat
    }

    /// 搜尋欄是否有焦點(Command-F)。
    package var isSearchFocused = false
    /// 對話欄推入的 Pane 終端機(主機 + pane id)。
    package var openedTerminal: ChatRoute?
    /// 聊天頂列用量環開的面板(#617)的開關要求次數:選單列快捷鍵(Option-Command-I)每按一次加一,
    /// 目前顯示的聊天畫面依次數變化切換面板;開關狀態本身是聊天畫面的暫時狀態(不存偏好、不會每開一個聊天就跳出)。
    package private(set) var conversationPanelToggleCount = 0

    /// 要求目前的聊天開關面板(快捷鍵用)。
    package func toggleConversationPanel() {
        conversationPanelToggleCount += 1
    }

    /// 新增聊天是不是推入在這個分頁上(#621:push,不是 sheet;左上「<」離開)。
    package var isNewChatOpen = false {
        didSet {
            if isNewChatOpen { navigation?.paneNavigated() } else { newChatPreselection = nil; newItemChoice = nil }
            if oldValue, !isNewChatOpen { newChatVisit &+= 1 }
        }
    }
    /// 新增頁每離開一次加一:建立中的頁面記下當時的值,結果回來時比對。
    package private(set) var newChatVisit = 0
    package var newChatPreselection: NewChatPreselection?
    /// 「＋」選的那一種(#1712)。
    package var newItemChoice: NewItemChoice?

    /// 建立成功回來:還在同一次開著的新增頁才收掉它並回傳 `true`(呼叫端打開新聊天);
    /// 使用者已經離開就留在目前的畫面。
    package func finishNewChat(startedIn visit: Int) -> Bool {
        guard visit == newChatVisit else { return false }
        isNewChatOpen = false
        return true
    }
}
