import Foundation
import Testing

/// 小控制項改系統原生的原始碼守門(#627、spec #612):不自畫的就不要長回來。
@Suite("小控制項用系統原生")
struct SmallControlsUsageTests {
    @Test("做完再送是系統 Toggle,停用時 .disabled,不再用按鈕假裝開關或跳 alert")
    func sendWhenDoneIsSystemToggle() throws {
        let toggle = try #require(try SourceScan.file("SendWhenDoneViews.swift").declaration("struct", "SendWhenDoneToggle"))
        #expect(toggle.contains("Toggle(isOn:"))
        #expect(toggle.contains(".disabled("))
        #expect(!toggle.contains(".alert("))
        #expect(!toggle.contains(".isToggle"))
        #expect(!toggle.contains(".opacity("))
    }

    @Test("流量頁整頁是系統 List,列尾 > 與分隔線由系統給")
    func dataUsageIsList() throws {
        let usage = try SourceScan.file("DataUsageView.swift")
        #expect(usage.contains("List {"))
        #expect(!usage.contains("*ScrollView*"))
        #expect(!usage.contains("Divider()"))
        #expect(!usage.contains(#""chevron.right""#))
        #expect(!usage.contains(".buttonStyle(.plain)"))
    }

    @Test("模型 sheet 的 Effort 列是 NavigationLink,不自放 chevron")
    func effortRowIsNavigationLink() throws {
        let capsule = try SourceScan.file("ModelCapsule.swift")
        #expect(capsule.contains("NavigationLink(value: ModelEffortRoute())"))
        #expect(!capsule.contains(#""chevron.forward""#))
    }

    @Test("Git 變更底部列與看圖用系統的 safeAreaBar／工具列,不自鋪 .bar 或自排浮動按鈕")
    func barsAreSystem() throws {
        let changes = try SourceScan.file("ChangesView.swift")
        #expect(changes.contains(".safeAreaBar(edge: .bottom)"))
        #expect(!changes.contains(".background(.bar)"))
        let viewer = try SourceScan.file("ImageViewer.swift")
        #expect(viewer.contains("SheetCloseToolbar"))
        #expect(viewer.contains("ToolbarItem(placement: .primaryAction)"))
        #expect(!viewer.contains(".buttonStyle(.glass)"))
        #expect(!viewer.contains("minWidth: 44"))
    }

    @Test("子 Agent 頁頂部是系統副標題,不自鋪 .bar")
    func subagentUsesNavigationSubtitle() throws {
        let screen = try #require(try SourceScan.file("DelegationViews.swift").declaration("struct", "SubagentScreen"))
        #expect(screen.contains(".navigationSubtitle("))
        #expect(!screen.contains(".background(.bar)"))
        #expect(!screen.contains("safeAreaInset"))
    }

    @Test("用量面板是系統 Section:不自畫圓角卡片底")
    func usagePanelUsesSections() throws {
        let usage = try SourceScan.file("ConversationUsageViews.swift")
        #expect(!usage.contains("AppSurface.groupedRow"))
        #expect(usage.contains(#"Text("This Chat").sheetGlassText()"#))
    }

    @Test("機密偵測清單是系統清單,按鈕在 safeAreaBar")
    func secretCheckUsesList() throws {
        let secret = try SourceScan.file("SecretCheckViews.swift")
        #expect(secret.contains("List {"))
        #expect(secret.contains(".safeAreaBar(edge: .bottom)"))
        // 文字鈕直接放在 sheet 玻璃上淺色只有 4.47:1,動作列要有 bar 底。
        #expect(secret.contains(".bottomActionBar()"))
        #expect(!secret.contains("Divider()"))
    }
}
