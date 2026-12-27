import Foundation
import Testing

/// 聊天頂列右上只剩〔用量環｜⋯〕(#617,spec #612):原始碼守門。
@Suite("聊天頂列用法")
struct ChatToolbarUsageTests {
    static let toolbarFiles = ["ConversationUsageViews.swift", "ConversationMoreMenu.swift", "ConversationPanel.swift"]

    @Test("工具列項目不自加 44pt 最小寬高,交給系統排版")
    func toolbarItemsDoNotForceSize() throws {
        for name in Self.toolbarFiles {
            let file = try SourceScan.file(name)
            #expect(!file.contains("minWidth: 44"), "\(name) 的工具列項目不要自加 44pt 寬度")
            #expect(!file.contains("minHeight: 44"), "\(name) 的工具列項目不要自加 44pt 高度")
            #expect(!file.contains("*circleDiameter*"), "\(name) 不要用自繪頂列的尺寸常數")
        }
    }

    @Test("聊天畫面頂端沒有標題(#739):沒有自畫膠囊、狀態點與權限盾牌")
    func conversationHasNoTitle() throws {
        // 使用者 2026-11-29 決定:聊天畫面頂端不要標題(推翻 2026-11-26 的標題膠囊);頁面不留小標題的細節在 PageTitleUsageTests。
        let title = try SourceScan.file("ConversationListContentBuilder.swift")
        #expect(!title.contains("placement: .principal"), "標題不放在工具列 principal")
        #expect(title.contains(".navigationTitle("), "仍設標題文字(VoiceOver、視窗標題、返回鈕用)")
        for file in SourceScan.files(.features) {
            #expect(!file.contains("*ConversationTitleView*"), "\(file.name) 不該再有舊的自畫標題膠囊")
            #expect(!file.contains("*titleCapsuleHeight*"), "\(file.name) 不該有標題膠囊尺寸")
            #expect(!file.contains(#""exclamationmark.shield""#), "\(file.name) 不該有橘色權限盾牌")
        }
    }

    @Test("沒有 Inspector 開關鈕,也沒有 sidebar.trailing")
    func noInspectorToggle() {
        for file in SourceScan.files(.features) {
            #expect(!file.contains(#""*conversation.inspectorToggle*""#), "\(file.name) 不該有 Inspector 開關鈕")
            #expect(!file.contains(#""*sidebar.trailing*""#), "\(file.name) 不該有側欄圖示")
            #expect(!file.contains(".inspector(isPresented"), "\(file.name) 不該有右側 Inspector 欄")
        }
    }

    @Test("用量環永遠顯示:不再依用量資料決定要不要放環")
    func usageRingAlwaysShown() throws {
        let list = try SourceScan.file("AgentListView.swift")
        #expect(!list.contains("if let usageSummary {"), "用量環不該因為沒有資料就不放")
        #expect(list.contains("UsageRingButton("))
    }

    @Test("Pane 終端機右上有同一個用量環(#1500),只有從聊天進來的才有、登入 Shell 沒有")
    func paneTerminalShowsSameUsageRing() throws {
        let list = try SourceScan.file("AgentListView.swift")
        #expect(list.contains("usageRing: model.features.chat ? usageRingData : nil"), "終端機模式放聊天同一個用量環")
        #expect(list.contains("openChat: model.features.chat ? { closeTerminal() } : nil"))
        // 能力翻轉(來源關閉、重開)不能換掉終端機畫面:只有一個 PaneTerminalView。
        #expect(list.matches("PaneTerminalView(").count == 1)
        let terminal = try SourceScan.file("PaneTerminalView.swift")
        #expect(terminal.contains("if let usageRing { UsageRingButton(data: usageRing) }"))
        let shell = try SourceScan.file("HostPickerViews.swift")
        #expect(!shell.contains("usageRing"), "登入 Shell 沒有 Agent,不放用量環")
    }

    @Test("頂列第一層有終端機按鈕(#844):順序是用量環、終端機、「⋯」,且只在能開終端機時顯示")
    func terminalButtonOnTopBar() throws {
        let list = try SourceScan.file("AgentListView.swift")
        #expect(list.contains("usageRing terminalButton.iconMonochrome() moreMenu.iconMonochrome()"), "頂列順序要是用量環、終端機按鈕、「⋯」")
        #expect(list.contains("PaneSwitchButton(.terminal)"), "頂列用共用的終端機按鈕元件")
        let terminal = try #require(list.all.window(after: "var terminalButton", tokens: 12))
        #expect(terminal.contains("makeTerminal != nil"), "不能開終端機時頂列不顯示這顆按鈕")
        let menu = try SourceScan.file("ConversationMoreMenu.swift")
        #expect(!menu.contains(#""terminal.open""#), "「⋯」選單不再列 Pane 終端機")
        #expect(!menu.contains(#""Pane Terminal""#), "「⋯」選單不再列 Pane 終端機")
    }

    @Test("面板:iPad／寬視窗 popover、iPhone sheet,左上 X")
    func panelPresentation() throws {
        let panel = try SourceScan.file("ConversationPanel.swift")
        #expect(panel.contains("popover(isPresented"))
        #expect(panel.contains("sheet(isPresented"))
        #expect(panel.contains("appSheet(detents: [.medium, .large])"))
        #expect(panel.contains("SheetCloseToolbar("))
    }

    @Test("面板只放用量與 Context(#712):模型、權限模式、做完再送、待辦、背景子 Agent 只從「⋯」選單進入")
    func panelHoldsOnlyUsageAndContext() throws {
        let panel = try SourceScan.file("ConversationPanel.swift")
        #expect(panel.contains("UsageContentView("))
        for removed in [
            "*PermissionModeSections*", "*SendWhenDoneSections*", "*TodoRows*", "*BackgroundAgentRows*",
            "*ModelContentView*", "*PanelModelPage*",
            #""*panel.model*""#, #""*panel.permissionMode*""#, #""*panel.todos*""#, #""*panel.backgroundAgents*""#,
        ] {
            #expect(!panel.contains(removed), "面板不該再有 \(removed)")
        }
        #expect(panel.contains(#""Usage & Context""#), "面板標題改成符合內容的名稱")
        #expect(!panel.contains(#""*Usage & Details*""#))
    }
}
