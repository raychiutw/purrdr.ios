import PurrdrCore

/// 聊天列表的兩個分頁:一般聊天,或 Bot 與 Bot 群組。
public enum ChatListKind: Hashable, CaseIterable, Sendable {
    case chats
    case bots

    public init(_ botKind: BotChatKind?) {
        self = botKind == nil ? .chats : .bots
    }
}
