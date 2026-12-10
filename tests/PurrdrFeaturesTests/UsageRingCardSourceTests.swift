import Foundation
import Testing

/// 用量圓環卡(#743)的原始碼守門:單獨的「用量」頁與到它的導覽已消失,主機頁用量區與聊天面板共用同一個圓環卡。
@Suite("用量圓環卡用法")
struct UsageRingCardSourceTests {
    /// 已移除的畫面型別與識別碼:任何檔案都不該再宣告或引用。
    static let removed = [
        "PlanUsageView", "PlanUsageScreen", "PlanUsageRingView", "UsageSectionView", "UsageSectionContainer", "UsageBarRow",
        "usageCapture",
    ]

    @Test("單獨的用量頁、頁面導覽與舊的用量條已消失")
    func standaloneUsagePageIsGone() {
        let files = SourceScan.files(.features)
        #expect(files.count > 50)
        for file in files {
            for name in Self.removed {
                #expect(!file.contains(name), "\(file.name) 還有 \(name)")
            }
            #expect(!file.contains(#""usage.capture.claudeCode""#), "\(file.name) 還有用量頁入口")
            #expect(!file.contains(#""Claude Code Usage""#), "\(file.name) 還有「Claude Code 用量」入口")
            #expect(!file.contains(#""planUsage.host""#), "\(file.name) 還有用量頁的主機選單")
        }
        #expect(!files.contains { $0.name == "PlanUsageView.swift" })
    }

    @Test("沒有任何 sheet 或推入的頁面是方案用量頁")
    func noUsageDestination() throws {
        let navigation = try SourceScan.file("TopNavigationModel.swift")
        #expect(!navigation.contains("planUsage"), "導覽還有方案用量頁")
        // 設定 tab 推進去的頁面只有 SettingsRoute 的幾種;唯一的用量頁是 #794(ADR-0023)要求的「所有主機用量」,不分主機的方案用量頁仍不存在。
        let route = try #require(try SourceScan.file("SettingsRoute.swift").declaration("enum", "SettingsRoute"))
        let usageCases = route.matches("*sage*").map { route.tokens[$0.range.lowerBound].text }
        #expect(Set(usageCases) == ["allUsage"], "SettingsRoute 除了所有主機用量頁,還有別的用量頁")
        let overview = try SourceScan.file("HostOverviewView.swift")
        #expect(!overview.contains("*sage*Screen"), "主機首頁還有用量頁")
    }

    @Test("主機頁用量區與聊天面板都用同一個圓環卡")
    func bothSurfacesUseRingCard() throws {
        #expect(try SourceScan.file("HostUsageSection.swift").contains("UsageRingCard("))
        #expect(try SourceScan.file("ConversationUsageViews.swift").contains("UsageRingCard("))
    }

    @Test("Context 也是圓環卡(#873):聊天面板沒有自畫的進度條卡片")
    func contextUsesRingCard() throws {
        let panel = try SourceScan.file("ConversationUsageViews.swift")
        #expect(panel.contains("UsageRingCard(context:"), "聊天面板的 Context 不是圓環卡")
        #expect(!panel.contains("Capsule().fill"), "聊天面板還有自畫的長條")
        #expect(!panel.contains("ProgressView(value:"), "聊天面板還有系統長條")
        for file in SourceScan.files(.features) {
            #expect(file.declaration("struct", "UsageCard") == nil, "\(file.name) 還有舊的進度條卡片 UsageCard")
        }
    }

    @Test("用量讀取的開關只在 Agent 展開內:主機頁用量區只導向 Agent 頁,不放開關也不開同意(#1265)")
    func usageReadingToggleLivesOnlyInAgentExpansion() throws {
        let section = try SourceScan.file("HostUsageSection.swift")
        #expect(section.contains("SettingsRoute.agents"))
        #expect(!section.contains("requestConsent"))
        #expect(!section.contains("turnOff"))
        #expect(!section.contains("Toggle("))
        let rows = try SourceScan.file("AgentUsageReadingRows.swift")
        #expect(rows.contains("requestConsent"))
        #expect(rows.contains("Toggle("))
        // 其他畫面不能再有讀用量的開關或同意入口。
        for file in SourceScan.files(.features) where file.name != "AgentUsageReadingRows.swift" && file.name != "PlanUsageModel.swift" {
            #expect(!file.contains("requestConsent"), "\(file.name) 不可自己開用量讀取的同意")
        }
    }

    @Test("圓環卡不截斷:文字可折行,寬度有上限(iPad 不拉成超寬)")
    func cardLayoutRules() throws {
        let card = try #require(try SourceScan.file("UsageRingCard.swift").declaration("struct", "UsageRingCard"))
        #expect(!card.contains(".lineLimit("), "圓環卡文字不要設行數上限")
        #expect(card.contains(".frame(maxWidth:"))
    }
}
