import Foundation
import Testing

/// 玻璃層級(DESIGN.md「Liquid Glass」):sheet 回到系統 Liquid Glass(#614,推翻 #533;半高透出玻璃、全高不透明由系統決定),
/// 不自訂 sheet 底色,detent 經 `appSheet(detents:)`;浮在內容上的跳到最新鈕用系統 `.glass` 按鈕樣式(#627),離線橫幅走 `floatingGlass`。
@Suite("玻璃層級用法")
struct GlassLevelUsageTests {
    @Test("sheet 用系統 Liquid Glass(#614,推翻 #533):不自訂 sheet 底色,不用 presentationBackground／appSheetBackground")
    func sheetsKeepSystemGlass() {
        let files = SourceScan.files(.features)
        #expect(files.count > 10)
        for file in files {
            #expect(!file.contains("presentationBackground("), "\(file.name) 不要蓋掉 sheet 的系統玻璃")
            #expect(!file.contains("*appSheetBackground*"), "\(file.name) 不要用自訂的不透明 sheet 底色")
            if file.name != "AppSurface.swift" {
                #expect(!file.contains(".presentationDetents("), "\(file.name) 的 detent 改用 appSheet(detents:)")
            }
        }
    }

    @Test("sheet 內的清單只隱藏預設底,不鋪不透明頁面底或列底")
    func sheetListsKeepSystemSurface() throws {
        // 新增聊天(#621)已是 push 的頁面,不是 sheet,不在這裡。
        // 只在 sheet 裡出現的畫面(聊天選單 sheet、歡迎頁、帳號與 Plus、新 worktree、主機信任)一律如此。
        for name in ["ModelCapsule.swift", "ConversationMenuSheets.swift", "WelcomeView.swift", "HostTrustView.swift", "PlusView.swift",
                     "AccountEntryViews.swift", "WorkspaceActionsViews.swift"] {
            let file = try SourceScan.file(name)
            #expect(!file.contains(".appGroupedList()"), "\(name) 的 sheet 清單改用 appSheetList()")
            #expect(file.contains(".appSheetList()"), "\(name) 找不到 appSheetList()")
        }
        let surface = try SourceScan.file("AppSurface.swift")
        let list = try #require(surface.declaration("func", "appSheetList"))
        #expect(!list.contains("listRowBackground"), "appSheetList 不再設不透明列底")
    }

    @Test("浮動玻璃只用系統 glassEffect,輔助功能設定交給系統(#614):沒有 forcesOpaqueGlass 旗標與自畫的不透明版本")
    func floatingGlassIsSystemOnly() throws {
        for file in SourceScan.files(.features) {
            #expect(!file.contains("*forcesOpaque*"), "\(file.name) 不要再有不透明玻璃旗標")
        }
        let glass = try SourceScan.file("FloatingGlass.swift")
        #expect(glass.contains(".glassEffect(.regular"))
        #expect(!glass.contains("accessibilityReduceTransparency"))
    }

    @Test("聊天面板(#617)不鋪自己的底色:iPhone sheet 透出系統玻璃,popover 用系統底")
    func conversationPanelKeepsSystemSurface() throws {
        let panel = try SourceScan.file("ConversationPanel.swift")
        #expect(!panel.contains("AppSurface."), "面板不鋪自訂底色")
        #expect(!panel.contains(".background("), "面板不鋪自訂底色")
    }

    @Test("新增聊天是 push 的頁面(#621),不是部分高度的 sheet")
    func newChatIsPushedPage() throws {
        #expect(try SourceScan.file("TopNavigationView.swift").contains("NewChatPage"))
        #expect(!(try SourceScan.file("NewChatView.swift")).contains("appSheet(detents:"))
    }

    @Test("跳到最新鈕用系統 .glass 按鈕樣式(#627),不自畫玻璃、不自加尺寸")
    func jumpToLatestUsesSystemGlassButton() throws {
        // 聊天與終端機共用 `JumpToLatestButton`(#922);兩個畫面都只能用它,不另寫一份樣式。
        let conversation = try SourceScan.file("ConversationView.swift")
        #expect(conversation.contains(#"JumpToLatestButton(identifier: "conversation.jumpToLatest")"#))
        #expect(conversation.all.window(after: "if jumpToLatestVisible", tokens: 12)?.contains("JumpToLatestButton(") == true,
                "聊天的跳到最新只在離底時顯示")
        let terminal = try SourceScan.file("PaneTerminalView.swift")
        #expect(terminal.all.window(after: "isAwayFromLatest", tokens: 20)?.contains("JumpToLatestButton(") == true,
                "終端機的回到最新只在離開最新時顯示")
        #expect(terminal.contains(#"JumpToLatestButton(identifier: "terminal.jumpToLatest")"#))
        #expect(!terminal.contains(".glass") && !terminal.contains("floatingGlass"), "終端機不自畫玻璃,只用共用元件")
        let button = try SourceScan.file("JumpToLatestButton.swift")
        let window = try #require(button.all.window(after: #""Jump to Latest""#, tokens: 120))
        #expect(window.contains(".buttonStyle(.glass)"))
        #expect(!window.contains("floatingGlass"))
        #expect(!window.contains(".frame(width: 44"))
    }

    @Test("資料用量頁:內容層不用玻璃,膠囊用共用的小型次要按鈕(#850)")
    func dataUsageHasNoContentGlass() throws {
        let usage = try SourceScan.file("DataUsageView.swift")
        #expect(!usage.contains("glassEffect*"))
        #expect(!usage.contains("floatingGlass*"))
        #expect(usage.contains("secondaryInlineButton(size: .compact)"))
        #expect(!usage.contains(".buttonBorderShape("))
    }

    @Test("停止鈕是系統 bordered 膠囊(#627),沒有自訂 ButtonStyle")
    func stopButtonIsSystemBordered() throws {
        let stop = try SourceScan.file("StopBar.swift")
        #expect(!stop.contains(": ButtonStyle"))
        #expect(!stop.contains("*StopBarButtonStyle*"))
        #expect(stop.contains("buttonStyle(.bordered)"))
        #expect(stop.contains(".buttonBorderShape(.capsule)"))
    }

    @Test("終端機按鍵列不用玻璃(#921):不透明底,沒有 glassEffect 與 GlassEffectContainer")
    func terminalKeyBarIsOpaque() throws {
        let view = try SourceScan.file("PaneTerminalView.swift")
        let bar = try #require(view.declaration("struct", "TerminalKeyBar"))
        #expect(!bar.contains("glassEffect"))
        #expect(!bar.contains("GlassEffectContainer"))
        #expect(bar.contains("AppSurface.groupedRow"))
    }

    @Test("終端機按鍵列的底色走 AppSurface 語意名(#921),不直接寫 UIColor;按鍵列常駐不分兩態;foldSplit 狀態在外層")
    func terminalKeyBarStructure() throws {
        let view = try SourceScan.file("PaneTerminalView.swift")
        #expect(!view.contains("secondarySystemGroupedBackground"))
        #expect(!view.contains("tertiarySystemGroupedBackground"))
        #expect(view.contains("AppSurface.groupedRow"))
        // 按鍵列常駐(#991):呈現不再依鍵盤焦點分「完整／鍵盤鈕」兩態。
        #expect(!view.contains("TerminalKeyBarPresentation"))
        #expect(!view.contains("showsFullKeyBar"))
        let bar = try #require(view.declaration("struct", "TerminalKeyBar"))
        // 按鍵列只有一個本地狀態:量測到的捲動區寬度(純版面)。要加新的 @State 就得改這條測試;
        // foldSplit 與按鍵列高度的狀態在外層,按鍵列用 @Binding 讀寫。
        #expect(bar.matches("@State").count == 1)
        #expect(bar.contains("@State private var scrollerWidth"))
        #expect(bar.contains("@Binding"))
    }

    @Test("遮擋的接線(#921、#991):量測回呼把按鍵列高度存進狀態、狀態交給終端機、終端機交給 visibleHeight;任一處改成 0 就紅")
    func obscuredBottomWiring() throws {
        let view = try SourceScan.file("PaneTerminalView.swift")
        #expect(view.contains("{ keyBarHeight = $0 }"))
        #expect(view.count("onGeometryChange(for:") == 1)
        #expect(!view.contains("keyboardButtonSize"))
        #expect(!view.contains("obscuredTrailingWidth"))
        #expect(view.contains("obscuredBottom: keyBarPlacement.obscuredBottom(keyBarHeight: keyBarHeight)"))
        #expect(view.contains("if screen.obscuredBottom != obscuredBottom { screen.obscuredBottom = obscuredBottom }"))
        #expect(view.contains("containerHeight: bounds.height, obscuredBottom: obscuredBottom)"))
        // 放置位置由規則決定,畫面不寫死:Pane 蓋、登入 Shell 排進版面;兩者都無條件顯示(常駐)。
        #expect(view.contains("TerminalKeyBarPlacement(resizesWithKeyboard: model.resizesWithKeyboard)"))
        #expect(view.contains("if keyBarPlacement == .inLayout {"))
        #expect(view.contains("if keyBarPlacement == .overlay {"))
        #expect(!view.contains("&& showsFullKeyBar"))
    }

    @Test("鍵盤鈕是單層圓鈕(#921)、常駐在按鍵列尾(#991):沒有 .background;唯讀停用同按鍵列、不再有特例")
    func keyboardToggleIsSingleLayerAndAccessible() throws {
        let view = try SourceScan.file("PaneTerminalView.swift")
        let toggle = try #require(view.declaration("struct", "KeyboardToggle"))
        #expect(!toggle.contains(".background("))
        #expect(toggle.contains(".disabled(!TerminalKeyBarState.isEnabled(isInteractive: isInteractive))"))
        #expect(!toggle.contains("keyboardToggleEnabled"))
        // 按鍵列常駐,不需要「鍵盤收起時 Esc 等鍵不在畫面上」的提示。
        #expect(!toggle.contains(".accessibilityHint("))
        let callSites = view.matches("KeyboardToggle(")
        #expect(callSites.count == 1, "鍵盤鈕只剩按鍵列尾端一個呼叫端")
        for call in callSites {
            let chain = view.all.modifierChain(after: call)
            #expect(!chain.contains(".background("), "第 \(call.line) 行的鍵盤鈕呼叫後面接了 .background")
            #expect(!chain.contains(".glassEffect("), "第 \(call.line) 行的鍵盤鈕呼叫後面接了 glassEffect")
        }
    }

    @Test("按鍵列相關宣告內的每個 .disabled( 一律是 TerminalKeyBarState.isEnabled(#991):新增一顆鍵繞過共用判斷就紅;無過時註解與裸數字內距")
    func keyBarDisablingSingleSource() throws {
        let view = try SourceScan.file("PaneTerminalView.swift")
        var total = 0
        for name in ["TerminalKeyBar", "BarKeyButton", "PasteKey", "KeyboardToggle"] {
            let decl = try #require(view.declaration("struct", name))
            let disabled = decl.count(".disabled(")
            let shared = decl.count(".disabled(!TerminalKeyBarState.isEnabled(isInteractive:")
            #expect(disabled == shared, "\(name) 有 .disabled( 沒走 TerminalKeyBarState.isEnabled")
            total += disabled
        }
        // 至少:每顆按鍵、貼上、鍵盤鈕三處(守住「全部刪掉」的退化)。
        #expect(total >= 3)
        #expect(!view.contains("遮擋只涵蓋右側"))
        #expect(!view.contains(".padding(.horizontal, 4)"))
        #expect(view.contains(".padding(.horizontal, TerminalScreenLayout.horizontalInset)"))
    }

    @Test("頂列字級按鈕是文字「Aa」(#991):系統 Menu 的文字 label,不自訂尺寸與字型,VoiceOver 維持 Text Size")
    func fontSizeMenuIsAaText() throws {
        let view = try SourceScan.file("PaneTerminalView.swift")
        let menu = try #require(view.declaration("struct", "FontSizeMenu"))
        #expect(menu.contains("Text(verbatim: \"Aa\")"))
        // 不用 Label:Label 在工具列會顯示標題 Text Size 而不是「Aa」(UI 測試以文字辨識發現,.labelStyle(.iconOnly) 也無效)。
        #expect(menu.contains(".accessibilityLabel(\"Text Size\")"))
        #expect(!menu.contains("Label {"))
        #expect(menu.contains(".accessibilityIdentifier(\"terminal.fontSize\")"))
        #expect(!menu.contains(".frame("))
        #expect(!menu.contains(".font("))
        #expect(!menu.contains("textformat.size\")"))
    }
}
