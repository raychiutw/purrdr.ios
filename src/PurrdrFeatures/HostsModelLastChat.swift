import PurrdrAgentFeatures
import PurrdrCore

/// 上次開著的聊天(#1707):重開 app 後回到它。只記主機加 Pane(或來源對話)的識別。
extension HostsModel {
    /// 某個視窗選取的聊天換了。記最後開的那一個;視窗離開聊天時只清掉自己記的,
    /// 所以停在列表的另一個視窗(iPad)不會蓋掉別的視窗。Demo 模式的聊天不記;終端機 Pane 不是聊天。
    func recordOpenChat(from old: ChatRoute?, to new: ChatRoute?) {
        guard !isDemoMode else { return }
        if let new, new.host != .demo, agentList.terminalTitle(of: new) == nil {
            lastChat.save(new)
        } else if let old, lastChat.load() == old {
            lastChat.save(nil)
        }
    }

    /// 要還原的聊天:一次啟動只交出一次(多視窗只有第一個還原);主機已移除時清掉記錄。
    func takeChatToRestore() -> ChatRoute? {
        // 這次讀不到主機清單就分不出主機是不是已移除:不還原,記錄留著。
        guard !didTakeLastChat, loadError == nil else { return nil }
        didTakeLastChat = true
        guard !isDemoMode, let chat = lastChat.load() else { return nil }
        guard case .host(let id) = chat.host, listedHostIDs.contains(id) else {
            lastChat.save(nil)
            return nil
        }
        return chat
    }
}
