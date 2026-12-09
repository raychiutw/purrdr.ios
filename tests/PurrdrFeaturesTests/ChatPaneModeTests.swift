import Foundation
import PurrdrAgentFeatures
@testable import PurrdrFeatures
import Testing

/// 聊天與終端機的模式記憶(#1193):每個聊天(主機 × pane)各記一個,沒記錄是聊天,刪除主機清掉那台的全部紀錄。
@Suite("聊天或終端機:上次的模式")
struct ChatPaneModeTests {
    private static func stores() -> [(String, any ChatModeStoring)] {
        let suite = "ChatPaneModeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return [("記憶體", InMemoryChatModes()), ("UserDefaults", UserDefaultsChatModes(defaults: defaults))]
    }

    @Test("沒有記錄預設是聊天")
    func defaultsToChat() {
        for (name, store) in Self.stores() {
            #expect(store.mode(hostKey: "a", paneID: "w1:p1") == .chat, "\(name)")
        }
    }

    @Test("每個聊天各記一個,互不影響")
    func perChat() {
        for (name, store) in Self.stores() {
            store.setMode(.terminal, hostKey: "a", paneID: "w1:p1")
            #expect(store.mode(hostKey: "a", paneID: "w1:p1") == .terminal, "\(name)")
            #expect(store.mode(hostKey: "a", paneID: "w1:p2") == .chat, "\(name) 同主機另一個聊天")
            #expect(store.mode(hostKey: "b", paneID: "w1:p1") == .chat, "\(name) 另一台主機同 pane id")
            store.setMode(.chat, hostKey: "a", paneID: "w1:p1")
            #expect(store.mode(hostKey: "a", paneID: "w1:p1") == .chat, "\(name) 切回聊天")
        }
    }

    @Test("刪除主機只清那台的紀錄")
    func forgetHost() {
        for (name, store) in Self.stores() {
            store.setMode(.terminal, hostKey: "a", paneID: "w1:p1")
            store.setMode(.terminal, hostKey: "a", paneID: "w1:p2")
            store.setMode(.terminal, hostKey: "b", paneID: "w1:p1")
            store.forget(hostKey: "a")
            #expect(store.mode(hostKey: "a", paneID: "w1:p1") == .chat, "\(name)")
            #expect(store.mode(hostKey: "a", paneID: "w1:p2") == .chat, "\(name)")
            #expect(store.mode(hostKey: "b", paneID: "w1:p1") == .terminal, "\(name) 別台主機不受影響")
        }
    }

    @Test("UserDefaults 的紀錄重新建立後仍在(app 重開)")
    func survivesReopen() {
        let suite = "ChatPaneModeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        UserDefaultsChatModes(defaults: defaults).setMode(.terminal, hostKey: "a", paneID: "w1:p1")
        #expect(UserDefaultsChatModes(defaults: defaults).mode(hostKey: "a", paneID: "w1:p1") == .terminal)
    }
}
