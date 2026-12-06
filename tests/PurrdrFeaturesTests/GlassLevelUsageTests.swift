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
        let conversation = try SourceScan.file("ConversationView.swift")
        let window = try #require(conversation.all.window(after: #""Jump to Latest""#, tokens: 120))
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

    @Test("終端機按鍵列的底色走 AppSurface 語意名(#921),不直接寫 UIColor;呈現只算一次;foldSplit 狀態在外層")
    func terminalKeyBarStructure() throws {
        let view = try SourceScan.file("PaneTerminalView.swift")
        #expect(!view.contains("secondarySystemGroupedBackground"))
        #expect(!view.contains("tertiarySystemGroupedBackground"))
        #expect(view.contains("AppSurface.groupedRow"))
        // 呈現規則只在一處用到,畫面不重複計算。
        #expect(view.count("TerminalKeyBarPresentation(") == 1)
        let bar = try #require(view.declaration("struct", "TerminalKeyBar"))
        #expect(!bar.contains("@State"))
        #expect(bar.contains("@Binding"))
    }

    @Test("遮擋的接線(#921):量測回呼把值存進狀態、狀態交給終端機、終端機交給 visibleHeight;任一處改成 0 就紅")
    func obscuredBottomWiring() throws {
        let view = try SourceScan.file("PaneTerminalView.swift")
        // 量測回呼:按鍵列高度、鍵盤鈕尺寸(改成 0 會讓遮擋永遠是 0)。
        #expect(view.contains("{ keyBarHeight = $0 }"))
        #expect(view.contains("{ keyboardButtonSize = $0 }"))
        #expect(view.count("onGeometryChange(for:") == 2)
        // 狀態交給終端機。
        #expect(view.contains("obscuredBottom: keyBarPresentation.obscuredBottom(placement: keyBarPlacement, keyBarHeight: keyBarHeight, keyboardButtonHeight: keyboardButtonSize.height)"))
        #expect(view.contains("obscuredTrailingWidth: keyBarPresentation.obscuredTrailingWidth(placement: keyBarPlacement, keyboardButtonWidth: keyboardButtonSize.width)"))
        #expect(view.contains("if screen.obscuredBottom != obscuredBottom { screen.obscuredBottom = obscuredBottom }"))
        #expect(view.contains("if screen.obscuredTrailingWidth != obscuredTrailingWidth { screen.obscuredTrailingWidth = obscuredTrailingWidth }"))
        // 終端機交給 visibleHeight。
        #expect(view.contains("containerHeight: bounds.height, obscuredBottom: obscuredBottom, obscuredTrailingWidth: obscuredTrailingWidth,"))
        #expect(view.contains("containerWidth: bounds.width, caretMaxX: terminalView.caretFrame.maxX"))
        // 放置位置由規則決定,畫面不寫死:Pane 蓋、登入 Shell 排進版面(含鍵盤鈕)。
        #expect(view.contains("TerminalKeyBarPlacement(resizesWithKeyboard: model.resizesWithKeyboard)"))
        #expect(view.contains("if keyBarPlacement == .inLayout {"))
        #expect(view.contains("if keyBarPlacement == .overlay && showsFullKeyBar {"))
        #expect(view.contains("if keyBarPlacement == .overlay && !showsFullKeyBar {"))
    }

    @Test("鍵盤鈕是單層圓鈕(#921):宣告本身與每個呼叫端的修飾鏈都沒有 .background;唯讀時停用、有 VoiceOver 提示")
    func keyboardToggleIsSingleLayerAndAccessible() throws {
        let view = try SourceScan.file("PaneTerminalView.swift")
        let toggle = try #require(view.declaration("struct", "KeyboardToggle"))
        #expect(!toggle.contains(".background("))
        #expect(toggle.contains(".disabled(!TerminalKeyBarPresentation.keyboardToggleEnabled("))
        #expect(toggle.contains(".accessibilityHint("))
        // 舊的雙層底寫在呼叫端:`KeyboardToggle(...).background(AppSurface.groupedRow, in: .circle)`。
        let callSites = view.matches("KeyboardToggle(")
        #expect(callSites.count == 3, "鍵盤鈕有 3 個呼叫端(版面內、蓋在上面、按鍵列尾端)")
        for call in callSites {
            let chain = view.all.modifierChain(after: call)
            #expect(!chain.contains(".background("), "第 \(call.line) 行的鍵盤鈕呼叫後面接了 .background")
            #expect(!chain.contains(".glassEffect("), "第 \(call.line) 行的鍵盤鈕呼叫後面接了 glassEffect")
        }
    }
}
