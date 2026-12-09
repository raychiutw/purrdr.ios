import Foundation
import Testing

/// 列尾 > 一律 push 的原始碼守門(#619、spec #612):入口不再用 sheet 開、Plus 功能列不換成帳號 sheet、
/// 會開選單的列用 ⋯ 而不是 >、功能列的 > 由系統 NavigationLink 給而不是自己畫。
@Suite("列尾 > 一律 push")
struct ChevronPushUsageTests {
    @Test("版面圖是下一頁,不是 sheet")
    func layoutIsPushed() throws {
        let layout = try SourceScan.file("SpacesLayoutView.swift")
        #expect(!layout.contains("*SpacesLayoutSheet*"), "版面圖不再是 sheet")
        #expect(!layout.contains("*SheetCloseToolbar*"), "下一頁左上是系統返回,不放關閉鈕")
        #expect(layout.contains("struct SpacesLayoutPage"))
        let list = try SourceScan.file("AgentListView.swift")
        #expect(!list.contains(".sheet(isPresented: $showsLayout"), "聊天的「顯示版面」要 push")
        #expect(list.contains(".navigationDestination(isPresented: $showsLayout)"))
        let actions = try SourceScan.file("WorkspaceActionsViews.swift")
        #expect(!actions.contains("case layout("), "列表的版面圖不再走 sheet 列舉")
        #expect(!actions.contains("navigationDestination(item:"), "版面圖與聊天只用路徑的單一目的地機制(#641)")
        #expect(actions.contains("navigationDestination(for: ChatsDestination.self)"))
        let spaces = try SourceScan.file("SpacesListView.swift")
        #expect(!spaces.contains("presentation.sheet = .layout"))
        #expect(spaces.contains("NavigationLink(value: ChatsDestination.layout("), "多 Pane 的 Tab 列是系統 NavigationLink")
        #expect(!spaces.contains(#""chevron.right""#), "列尾的 > 由 NavigationLink 給,不自己放")
        #expect(!spaces.contains("presentation.layoutRoute"), "Tab 列不再用 Button 設 layoutRoute")
    }

    @Test("聊天 tab 窄視窗是 NavigationStack(path:),列表不帶 selection")
    func chatsStackUsesPath() throws {
        let top = try SourceScan.file("TopNavigationView.swift")
        #expect(top.contains("NavigationStack(path: $navigation.chatsPath)"))
        #expect(!top.contains(".navigationDestination(item: $navigation.selectedChat)"), "item 與 value 不混用")
        let list = try SourceScan.file("AgentListView.swift")
        #expect(list.contains("window != nil && !pushesChats"), "窄視窗的 List 不能有 selection(push 後第一下返回會被吃掉)")
        #expect(!list.contains("*listSizeClass*"), "推入或選取看視窗層級 size class,列表欄自己的環境值在 split view 欄內可能是 compact")
        #expect(top.contains("pushesChats: sizeClass == .compact"))
    }

    @Test("流量主機明細是下一頁,不是 sheet")
    func dataUsageHostDetailIsPushed() throws {
        let usage = try SourceScan.file("DataUsageView.swift")
        #expect(!usage.contains("*DataUsageHostSheet*"))
        #expect(!usage.contains("*detailHostID*"))
        #expect(usage.contains("NavigationLink(value: DataUsageHostRoute("))
        #expect(usage.contains(".navigationDestination(for: DataUsageHostRoute.self)"))
    }

    @Test("Plus 功能列是純說明列(#853、#1154):不推頁、不換成帳號 sheet,也不自己畫 >")
    func plusFeatureRowsPush() throws {
        let plus = try SourceScan.file("PlusView.swift")
        #expect(!plus.contains("NavigationLink"), "功能列只說明,不推頁")
        #expect(!plus.contains(#""chevron.right""#), "> 由 NavigationLink 給")
        let top = try SourceScan.file("TopNavigationView.swift")
        #expect(!top.contains("navigation.sheet = .member }))"), "付費牆的功能列不再換成帳號 sheet")
        #expect(!(try SourceScan.file("PlusFeatures.swift")).contains("*dismissesOnOpen*"))
    }

    @Test("會開選單的通知裝置列用 ⋯,不用 >")
    func menuRowsUseEllipsis() throws {
        let devices = try SourceScan.file("PushDevicesSection.swift")
        #expect(!devices.contains(#""chevron.right""#))
        #expect(devices.contains(#""ellipsis""#))
    }
}
