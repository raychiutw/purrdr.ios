import PurrdrFeatures
import SwiftUI
import Testing

/// iPad 選單列(#522):顯示方式、Agent 選單的項目、快捷鍵與停用條件。
@Suite("iPad 選單指令")
struct KeyboardMenuTests {
    private func key(_ c: KeyboardCommand) -> String {
        "\(c.shortcut.key.character)|\(c.shortcut.modifiers.rawValue)"
    }

    @Test("顯示方式選單:聊天、檔案、流量、設定依序是 Command-1 到 4,再來 Option-Command-I")
    func viewMenuItems() {
        #expect(KeyboardCommand.viewMenu == [.showChats, .showBots, .showFiles, .showTraffic, .showSettingsTab, .toggleConversationPanel])
        let digits: [(KeyboardCommand, Character, TopLevelTab)] = [
            (.showChats, "1", .chats), (.showBots, "2", .bots), (.showFiles, "3", .files), (.showTraffic, "4", .traffic),
            (.showSettingsTab, "5", .settings),
        ]
        for (command, digit, tab) in digits {
            #expect(command.shortcut.key.character == digit, "\(command)")
            #expect(command.shortcut.modifiers == .command, "\(command)")
            #expect(command.tab == tab, "\(command)")
        }
        #expect(KeyboardCommand.toggleConversationPanel.shortcut.key.character == "i")
        #expect(KeyboardCommand.toggleConversationPanel.shortcut.modifiers == [.command, .option])
        #expect(KeyboardCommand.toggleConversationPanel.tab == nil)
    }

    @Test("Agent 選單:加上在新視窗開啟(Option-Command-O),既有項目不變")
    func agentMenuItems() {
        #expect(KeyboardCommand.agentMenu == [.nextAgent, .previousAgent, .search, .openTerminal, .openInNewWindow])
        #expect(KeyboardCommand.openInNewWindow.shortcut.key.character == "o")
        #expect(KeyboardCommand.openInNewWindow.shortcut.modifiers == [.command, .option])
    }

    @Test("既有快捷鍵不變")
    func existingShortcutsUnchanged() {
        #expect(key(.newChat) == "n|\(EventModifiers.command.rawValue)")
        #expect(key(.search) == "f|\(EventModifiers.command.rawValue)")
        #expect(key(.openTerminal) == "t|\(EventModifiers([.command, .shift]).rawValue)")
        // App Settings… 是 Option-Command-,(Command-, 是 iPadOS 系統自動的 Settings…,見 KeyboardCommandTests)。
        #expect(key(.settings) == ",|\(EventModifiers([.command, .option]).rawValue)")
    }

    @Test("快捷鍵不與「新視窗」(Option-Command-N)重複")
    func noClashWithNewWindow() {
        let newWindow = "n|\(EventModifiers([.command, .option]).rawValue)"
        #expect(!KeyboardCommand.allCases.map(key).contains(newWindow))
    }

    @Test("在新視窗開啟:沒有選取的聊天、或不支援多視窗時停用")
    func openInNewWindowEnabled() {
        #expect(!KeyboardCommand.openInNewWindow.isEnabled(in: KeyboardCommandContext(hasSelectedChat: false)))
        #expect(KeyboardCommand.openInNewWindow.isEnabled(in: KeyboardCommandContext(hasSelectedChat: true)))
        #expect(!KeyboardCommand.openInNewWindow.isEnabled(
            in: KeyboardCommandContext(hasSelectedChat: true, supportsMultipleWindows: false)))
    }

    @Test("用量與詳細資料面板(#617):要在聊天 tab、選了 Agent 對話才能用(不看視窗寬度,窄視窗也是 sheet),其餘停用")
    func conversationPanelEnabled() {
        let ready = KeyboardCommandContext(hasSelectedChat: true, hasSelectedConversation: true)
        #expect(KeyboardCommand.toggleConversationPanel.isEnabled(in: ready))
        var c = ready
        c.hasSelectedConversation = false
        #expect(!KeyboardCommand.toggleConversationPanel.isEnabled(in: c))
        c = ready
        c.tab = .settings
        #expect(!KeyboardCommand.toggleConversationPanel.isEnabled(in: c))
        c = ready
        c.isWideWindow = false
        #expect(KeyboardCommand.toggleConversationPanel.isEnabled(in: c), "窄視窗也能開(面板在窄視窗是 sheet)")
    }

    @Test("切 tab 的項目一律可用;面板的名稱是「Show Usage & Context」,不再叫 Inspector")
    func tabsAlwaysEnabledAndPanelTitle() {
        for command in [KeyboardCommand.showChats, .showBots, .showFiles, .showTraffic, .showSettingsTab] {
            #expect(command.isEnabled(in: KeyboardCommandContext()))
        }
        #expect(KeyboardCommand.toggleConversationPanel.titleText(in: KeyboardCommandContext()) == "Show Usage & Context")
    }
}
