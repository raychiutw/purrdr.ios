import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// #1417 設定頁整理:連線方式無圖示、中繼用量只在中繼服務頁、ADE 欄位、Agent 設定直接顯示、主機列用標準列樣式。
@Suite("設定頁整理(#1417)")
struct SettingsPolish1417Tests {
    @Test("連線方式標示沒有圖示,中繼模式也只寫名稱")
    func connectionBadgeHasNoIcon() throws {
        let badge = try #require(ConnectionBadge(method: .relay, status: .online))
        #expect(badge.text == "Relay Mode")
        #expect(badge.voiceOver == "Connected through Relay Mode")
        #expect(!(try SourceScan.file("ConnectionBadge.swift").contains("symbol")), "ConnectionBadge 不該再有圖示")
        let page = try SourceScan.file("ConnectionMethodsPage.swift")
        #expect(!page.contains("symbolName"), "連線方式頁的各組連線不該有圖示")
        #expect(!(try SourceScan.file("HostOverviewView.swift").contains("badge.symbol")), "主機頁連線方式列不該畫圖示")
    }

    @Test("中繼用量不在主機頁,只在中繼服務頁")
    func relayUsageLivesOnRelayServicesPage() throws {
        #expect(!(try SourceScan.file("HostOverviewView.swift").contains("HostRelayUsageRow")))
        #expect(SourceScan.files(.features).allSatisfy { !$0.contains("HostRelayUsageRow") })
        #expect(try SourceScan.file("RelayBindingSection.swift").contains("RelayUsageSection(model: usage)"))
    }

    @Test("ADE 欄位:連線中與線上才有,值是 herdr 版本;讀不到版本就沒有")
    func adeField() {
        let online = HostHomeLayoutTests.overview()
        #expect(online.adeValue == "herdr 0.9.6")
        #expect(HostHomeLayoutTests.overview(status: .needsPairing, connection: .https).adeValue == nil)
        #expect(!(try! SourceScan.file("HostOverviewView.swift").contains("overview.herdrLine.map")), "原本的副標題要被 ADE 列取代")
        let view = try! SourceScan.file("HostOverviewView.swift")
        #expect(view.contains(#"HostRowLabel(title: "ADE""#), "ADE 列沿用「主機通知」列的 HostRowLabel")
        #expect(view.contains(#"HostRowLabel(title: "Connection Methods""#), "連線方式列沿用 HostRowLabel")
        #expect(HostHomeLayout.settingsRows(for: online, content: .all).first == .ade)
        let unpaired = HostHomeLayoutTests.overview(status: .needsPairing, connection: .https)
        #expect(!HostHomeLayout.settingsRows(for: unpaired, content: .all).contains(.ade))
    }

    @Test("Agent 開著才直接顯示設定;關著不顯示;沒有展開標題")
    func agentSettingsInline() throws {
        let on = AgentExpansionPlan.make(agent: .claude, isEnabled: true, showsIntegration: false, isReadOnly: false)
        #expect(on.showsInline)
        let off = AgentExpansionPlan.make(agent: .claude, isEnabled: false, showsIntegration: false, isReadOnly: false)
        #expect(!off.showsInline)
        let agents = try SourceScan.file("HostAgentPages.swift")
        #expect(!agents.contains("DisclosureGroup(isExpanded: expansion"))
    }

    @Test("設定根頁的主機列與其他列同一種 Label 樣式:圖示只是一個沒有尺寸修飾的 Image")
    func hostRowUsesStandardLabel() throws {
        let row = try #require(try SourceScan.file("SettingsTab.swift").declaration("struct", "SettingsHostRow"))
        #expect(!row.contains("HostIconBadge"))
        #expect(row.contains("Label {"), "主機列是標準 Label(title、icon 兩個閉包)")
        #expect(row.contains("} icon: {"))
        #expect(row.contains("Image(symbolName:"))
        // 圖示不准自訂尺寸或位置:交給標準 Label,才會和其他設定列(Usage、Add Host…)的圖示欄一致。
        for modifier in [".frame(", ".scaleEffect(", ".resizable(", ".imageScale(", ".padding(", ".offset(", ".background("] {
            #expect(!row.contains(modifier), "SettingsHostRow 不准用 \(modifier)")
        }
        // 其他設定列(例如中繼服務)也是標準 Label(title:systemImage:),兩者在同一個清單、共用清單的圖示著色。
        #expect(try SourceScan.file("SettingsTab.swift").contains("Label(\"Relay Services\", systemImage:"))
    }

    @Test("Agent 區只有一個 Section,每種 Agent 的列與內容都在裡面(#1485)")
    func agentsAreOneSection() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("src/PurrdrFeatures/HostAgentPages.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        let start = try #require(text.range(of: "struct HostAgentsContent"))
        let end = try #require(text.range(of: "struct AgentHookConsents"))
        let body = String(text[start.lowerBound..<end.lowerBound])
        let section = try #require(body.range(of: "Section {"))
        let loop = try #require(body.range(of: "ForEach(model.rows)"))
        #expect(section.lowerBound < loop.lowerBound, "Section 要包住所有 Agent 的 ForEach,不是每種 Agent 一個")
    }
}
