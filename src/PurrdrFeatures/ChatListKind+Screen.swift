import PurrdrAgentFeatures
import SwiftUI

/// 聊天與 Bot 兩個分頁畫面上不一樣的地方(#1739),集中在這裡。
extension ChatListKind {
    var tab: TopLevelTab { self == .chats ? .chats : .bots }
    var title: LocalizedStringKey { self == .chats ? "Chats" : "Bot" }
    var newItemTitle: LocalizedStringKey { self == .chats ? "New Chat" : "New Bot" }
    var emptyTitle: LocalizedStringKey { self == .chats ? "No Agents" : "No Bots" }
    var emptySymbol: String { self == .chats ? "bubble.left.and.text.bubble.right" : "person.crop.circle" }
    var emptyDescription: LocalizedStringKey {
        self == .chats ? "Agents you start on your hosts appear here." : "Bots and bot groups from your hosts appear here."
    }
    func noneText(onHost name: String) -> Text {
        self == .chats ? Text("No agents on \(name).") : Text("No bots on \(name).")
    }
    /// herdr 還沒準備好只影響一般聊天。
    var showsHostSetup: Bool { self == .chats }
    /// 沒有任何可新增的種類時:聊天分頁照舊給「＋」(進去說明怎麼設定),Bot 分頁不給。
    var alwaysOffersNewItem: Bool { self == .chats }
}
