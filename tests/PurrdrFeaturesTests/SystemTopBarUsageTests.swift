import Foundation
import Testing
@testable import PurrdrDesign

/// 第一階頂列一律用系統元件(#615、spec #612):不隱藏系統導覽列改自繪頂列,不自畫漸層遮罩、搜尋欄或膠囊,
/// 工具列項目不自加寬度。守門原始碼,擋這些做法長回來。
@Suite("系統頂列用法")
struct SystemTopBarUsageTests {
    /// 明文放行的檔案:Pane 終端機畫面(DESIGN「終端機全螢幕」例外,#920)往上捲時以系統
    /// `toolbarVisibility(…, for: .navigationBar)` 隱藏導覽列,點一下或捲回最底恢復;其他畫面一律不行。
    private static let navigationBarHidingAllowed: Set<String> = ["PaneTerminalView.swift"]

    @Test("不隱藏系統導覽列(任何 toolbarVisibility／toolbar(…, for: .navigationBar);只有終端機全螢幕明文放行)")
    func neverHidesNavigationBar() {
        let files = SourceScan.files(.features)
        #expect(files.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        for file in files where !Self.navigationBarHidingAllowed.contains(file.name) {
            #expect(!Self.hidesNavigationBar(file), "\(file.name) 隱藏了系統導覽列;頂列要用系統的 navigationTitle／toolbar／searchable")
        }
    }

    /// 不論寫成字面 `.hidden` 或三元式、變數,只要對 navigationBar 設可見度就算。
    private static func hidesNavigationBar(_ file: SourceFile) -> Bool {
        file.contains(".toolbarVisibility(") && file.contains("for: .navigationBar")
            || file.contains(".toolbar(") && file.contains("for: .navigationBar")
                && (file.contains(".hidden") || file.contains(".visibility"))
    }

    @Test("放行名單只有終端機全螢幕,且那個檔案真的有用到(沒用到就不該放行)")
    func allowlistIsOnlyTerminalAndUsed() {
        // 對原始碼掃描的結果比對(不是拿常數比自己的字面值):實際隱藏導覽列的檔案只有終端機畫面。
        let hiding = Set(SourceScan.files(.features).filter(Self.hidesNavigationBar).map(\.name))
        #expect(hiding == ["PaneTerminalView.swift"], "實際隱藏導覽列的檔案:\(hiding.sorted())")
        #expect(Self.navigationBarHidingAllowed == hiding)
        let terminal = SourceScan.files(.features).first { $0.name == "PaneTerminalView.swift" }
        #expect(terminal?.contains(".toolbarVisibility(") == true, "放行的檔案已不隱藏導覽列,請移出放行名單")
    }

    @Test("頂列檔案不自畫:沒有漸層遮罩、捲動量測、floatingGlass 膠囊、自畫搜尋欄、自訂寬度")
    func topBarFileDrawsNothing() throws {
        let topBar = try SourceScan.file("TopBarViews.swift")
        for pattern in ["*LinearGradient*", "*onScrollGeometryChange*", "*floatingGlass*", "*TextField(", "Capsule()", ".frame(width:", ".frame(minWidth:"] {
            #expect(!topBar.contains(pattern), "TopBarViews.swift 不該自己畫頂列(\(pattern));交給系統")
        }
        #expect(topBar.contains(".searchable("), "頂列搜尋要用系統 searchable")
        #expect(topBar.contains("ToolbarItemGroup"), "電腦圖示與＋要放同一個 ToolbarItemGroup 讓系統合成膠囊")
        #expect(!topBar.contains("ToolbarSpacer"), "頂列沒有頭像(帳號搬進設定 tab,#852),不需要 ToolbarSpacer")
    }

    @Test("頂列按鈕一律系統單色:電腦圖示、＋都明確 .tint(.palette(.ink)),不吃 tab 內容的主色 tint")
    func toolbarItemsAreMonochrome() throws {
        let topBar = try SourceScan.file("TopBarViews.swift")
        let toolbar = try #require(topBar.declaration("struct", "TopBarToolbar"))
        // 每個 tab 的內容都套了 .tint(AccentTintStyle()),工具列項目不自己指定就會變成主色(0.52 TestFlight 截圖)。
        #expect(toolbar.count(".tint(.palette(.ink))") >= 2, "電腦圖示與「＋」都要 .tint(.palette(.ink))")
    }

    @Test("標題樣式交給系統:不強制 .large(iPad 列表欄照 iPadOS 預設 inline)")
    func titleDisplayModeFollowsSystem() throws {
        let topBar = try SourceScan.file("TopBarViews.swift")
        #expect(!topBar.contains("navigationBarTitleDisplayMode(.large)"), "不強制大標題;iPad 列表欄走系統預設")
        #expect(topBar.contains("navigationBarTitleDisplayMode(.automatic)"), "標題樣式明確交給系統")
    }
}

/// 選主機全 app 只有一種長相:頂列右上電腦圖示選單(#616、spec #612)。設定 tab 例外:根頁就是主機清單(#851)。
@Suite("選主機只有電腦圖示選單")
struct HostPickerSingleStyleTests {
    @Test("主機頁內沒有主機清單(hostListSection、hosts.host.<名稱> 列)")
    func overviewHasNoHostList() throws {
        let overview = try SourceScan.file("HostOverviewView.swift")
        #expect(!overview.contains("*hostListSection*"), "主機頁內不放主機清單,選主機在右上電腦圖示選單")
        #expect(!overview.contains(#""hosts.host.*""#), "主機頁內不放主機清單列")
    }

    @Test("設定 tab 的頂列只有「＋」:沒有電腦圖示選單,也不改選取中主機")
    func settingsTabHasOnlyPlus() throws {
        let settings = try SourceScan.file("SettingsTab.swift")
        #expect(!settings.contains("hostMenu:"), "設定 tab 沒有電腦圖示選單")
        #expect(!settings.contains("HostSelectionMenu("))
        #expect(!settings.contains("selectedHostPicker"))
        #expect(!settings.contains("hosts.select("), "在設定瀏覽主機不改選取中主機")
        #expect(settings.contains("TopBarPlusButton("))
    }
}

/// 檔案 tab 的資料夾是 push(#620、spec #612):點資料夾推入下一層,不在原頁換內容。
@Suite("檔案資料夾用 push")
struct FilesPushUsageTests {
    @Test("資料夾瀏覽以 navigationDestination 推入下一層,不再直接 model.open 原地換內容")
    func foldersArePushed() throws {
        let view = try SourceScan.file("FolderBrowserView.swift")
        #expect(!view.contains("model.open("), "點資料夾要 push,不要原地換內容")
        #expect(view.contains("FolderRoute"), "每層資料夾是一個路由")
        #expect(try SourceScan.file("HostPickerViews.swift").contains("navigationDestination(for: FolderRoute.self)"), "檔案 tab 的下一層要用 navigationDestination 推入")
        #expect(try SourceScan.file("TopLevelTabs.swift").contains("NavigationStack(path:"), "檔案 tab 的 NavigationStack 要綁路徑,麵包屑才能跳層")
    }

    @Test("空資料夾與搜尋無結果用系統的 ContentUnavailableView")
    func emptyStatesAreSystem() throws {
        let view = try SourceScan.file("FolderBrowserView.swift")
        #expect(view.contains("ContentUnavailableView.search("), "搜尋無結果用系統搜尋版本")
        #expect(!view.contains(#"Text("This folder is empty.")"#), "空資料夾不要用純文字列")
    }
}

/// 新增聊天是 push、主機是表單第一格(#1741);登入 Shell 用右上電腦圖示選單,沒有標題膠囊(#621、spec #612)。
@Suite("新增聊天 push 與選主機選單")
struct NewChatPushUsageTests {
    @Test("標題膠囊 SheetHostPicker 不存在;新增聊天的主機在表單第一格,登入 Shell 用右上電腦圖示選單")
    func hostPickerIsToolbarMenu() throws {
        for file in SourceScan.files(.features) {
            #expect(!file.contains("*SheetHostPicker*"), "\(file.name) 還在用標題膠囊選主機")
        }
        #expect(try SourceScan.file("HostPickerViews.swift").contains("struct HostMenuButton"))
        let chat = try SourceScan.file("NewChatView.swift")
        #expect(chat.contains("NewItemHostSection("))
        #expect(!chat.contains("HostMenuButton("), "新增表單右上沒有主機切換(#1741)")
        #expect(!(try SourceScan.file("SourceCreationView.swift")).contains("HostMenuButton("))
        // 主機圖示「無」留空位,不代畫桌機(DESIGN「主機圖示」)。
        let section = try SourceScan.file("NewItemHostViews.swift")
        #expect(section.contains("HostIconBadge("))
        #expect(!section.contains(#""desktopcomputer""#))
        #expect(!chat.contains("placement: .principal"), "新增聊天標題用系統大標題,不放自畫的主機鈕")
        #expect(try SourceScan.file("PaneTerminalView.swift").contains("HostMenuButton("))
    }

    @Test("新增聊天不是 sheet:沒有 NavigationStack、presentationDetents,由導覽 push")
    func newChatIsPushed() throws {
        let view = try SourceScan.file("NewChatView.swift")
        for pattern in ["*NavigationStack*", "appSheet(", "*presentationDragIndicator*", "*interactiveDismissDisabled*"] {
            #expect(!view.contains(pattern), "新增聊天是 push,不該有 \(pattern)")
        }
        let top = try SourceScan.file("TopNavigationView.swift")
        // 窄視窗推進列表堆疊(TopNavigationView),寬視窗推進對話欄的堆疊(WindowDetail)。
        #expect(top.contains(".navigationDestination(isPresented: sizeClass == .compact ? $navigation.isNewChatOpen : .constant(false))"))
        #expect(try SourceScan.file("WindowViews.swift").contains(".navigationDestination(isPresented: $navigation.isNewChatOpen)"), "寬視窗在對話欄推入")
        #expect(!top.contains("case .newChat:"), "新增聊天不再是 sheet 的一種")
        #expect(!(try SourceScan.file("TopNavigationModel.swift")).contains("case newChat"), "TopLevelSheet 沒有 newChat")
    }

    @Test("新增聊天的資料夾瀏覽是推進來的一頁(原地換資料夾,選定只退一次),頁面用 appGroupedList")
    func folderPickerIsPushed() throws {
        let view = try SourceScan.file("NewChatView.swift")
        #expect(view.contains("FolderPickerRoot(model: model)"))
        #expect(!view.contains("FolderPickerLevelView") && !view.contains("FolderPickerFlow"), "不逐層 push,也沒有逐層退出的流程(#1554)")
        #expect(!view.contains("NavigationLink(value:"), "新增聊天本身是 isPresented 的 push,裡面不用「值的導覽」(會讓系統把新增聊天又推一次)")
        #expect(!view.contains("navigationDestination(item:") && !view.contains("navigationDestination(for:"))
        #expect(!view.contains(".appSheetList()"), "pushed 頁面用 appGroupedList")
    }

    @Test("新增聊天選資料夾只靠瀏覽點選:瀏覽頁沒有手動輸入欄,後備輸入欄也不放 ~/ 之類會誤解的範例(使用者決定)")
    func folderPickerHasNoTypedPath() throws {
        let view = try SourceScan.file("NewChatView.swift")
        // 字串字面值是單一 token:pattern 要寫成字串字面值(含引號)才命中。
        #expect(!view.contains(#""folderPicker.path""#), "瀏覽頁不放輸入路徑欄")
        #expect(!view.contains(#""Type a Location""#))
        #expect(!view.contains(#""~/*""#), "不放 ~/ 開頭的範例")
        #expect(!(try SourceScan.file("NewChatModel.swift")).contains("func goTo("), "沒有手輸路徑的入口")
    }

    @Test("資料夾列是系統 NavigationLink,不自放 chevron、不用 plain 按鈕(#621)")
    func folderRowsUseNavigationLink() throws {
        let browser = try SourceScan.file("FolderBrowserView.swift")
        let row = try #require(browser.declaration("struct", "FolderEntryRow"))
        #expect(row.contains("NavigationLink(value: route)"))
        #expect(!row.contains("*chevron*") && !row.contains(#""*chevron*""#), "列尾 > 由 NavigationLink 給")
        #expect(!row.contains(".buttonStyle(.plain)"))
        #expect(!browser.contains("Rectangle().fill(.bar)"), "麵包屑不自鋪 .bar 材質")
        #expect(!browser.contains(#".alert("Can’t Upload""#), "上傳失敗寫在頁面上,不彈對話框")
        let chat = try SourceScan.file("NewChatView.swift")
        #expect(chat.contains(".safeAreaBar(edge: .top)"), "資料夾瀏覽頂部固定列用系統 safeAreaBar")
        #expect(chat.contains(#"ContentUnavailableView("No Folders""#), "空資料夾用系統空狀態")
    }

    @Test("終端機標題用系統標題＋副標題,不自畫;TopBarMetrics 不留不用的常數")
    func terminalTitleAndMetrics() throws {
        let terminal = try SourceScan.file("PaneTerminalView.swift")
        #expect(terminal.contains(".navigationSubtitle("))
        #expect(!terminal.contains("struct TerminalTitle"), "終端機標題不自畫兩行 principal")
        #expect(!terminal.contains("placement: .principal"))
        for file in SourceScan.files(.features) {
            #expect(!file.contains("*controlHeight*"), "\(file.name) 還在用 TopBarMetrics.controlHeight")
            #expect(!file.contains("*TopBarMetrics*"), "\(file.name) 頂列尺寸全交給系統,不再有 TopBarMetrics(#615)")
        }
    }
}
