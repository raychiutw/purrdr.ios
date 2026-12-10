import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

@testable import PurrdrFeatures

/// 聊天列改版(#1255、設計稿 A2):三行、主機優先、無 Agent 短名與用量環、狀態上色、篩選圖示。
@Suite("聊天列改版 A2")
struct ChatRowRedesignTests {
    private func tab(status: AgentStatus, host: String = "Studio", workspace: String = "ledger", preview: AgentRow.Preview = .message("好,已經改好了", fromYou: false)) -> SpacesTab {
        var tab = SpacesTab(
            host: .demo, key: "w1:t1", title: "Tab 1", target: .pane(ChatRoute(host: .demo, paneID: "w1:p1")),
            avatar: .agent(kind: "claude", status: status), tabName: "修 CSV 匯出", contentTitle: "修 CSV 匯出",
            agent: AgentRow(
                paneID: "w1:p1", title: "x", subtitle: "", preview: preview, time: .now, status: status,
                progress: AgentProgress(contextPercent: 42)))
        tab.hostName = host
        tab.workspace = workspace
        return tab
    }

    // MARK: 截斷規則

    @Test("主機上限 12:12 字以內完整,第 13 字起截成 11 字加刪節號")
    func hostLimit12() {
        #expect(ChatRowLabels.rowHostLimit == 12)
        #expect(ChatRowLabels.rowHostName("ray-mac-mini") == "ray-mac-mini")
        #expect(ChatRowLabels.rowHostName("ray-mac-mini2") == "ray-mac-min…")
        #expect(ChatRowLabels.rowHostName("Studio Mac") == "Studio Mac")
        // 推播與即時動態的規則不變(仍是 8)
        #expect(ChatRowLabels.hostName("Studio Mac") == "Studio…")
        #expect(ChatRowLabels.hostNameLimit == 8)
    }

    @Test("主機極長才省略;12 字以內與 Workspace 原樣")
    func hostAndWorkspaceText() {
        let location = ChatRowLocation(hostName: "ray-mac-mini", workspace: "purrdr.ios-fulltest")
        #expect(location.host == "ray-mac-mini")
        #expect(location.workspace == "purrdr.ios-fulltest")
        #expect(ChatRowLocation(hostName: "a-very-long-host-name", workspace: "w").host == "a-very-long…")
    }

    @Test("第二行版面(原始碼守門):主機 fixedSize 加較高 layoutPriority,Workspace 一行、尾端省略、較低 priority")
    func locationLineLayoutIsLocked() throws {
        let row = try SourceScan.file("ChatRowView.swift")
        // 主機:不折行(lineLimit 依 hostWrapsLines)、水平 fixedSize、較高 priority。
        #expect(ChatRowLocation.hostLayoutPriority > ChatRowLocation.workspaceLayoutPriority)
        #expect(!ChatRowLocation.hostWrapsLines)
        // 一般版面的主機文字(緊接在 `Text(verbatim: location.host)` 後的修飾鏈)要有水平 fixedSize 與較高 priority。
        let hostChains = row.matches("Text(verbatim: location.host)").map { row.all.modifierChain(after: $0) }
        #expect(hostChains.contains {
            $0.contains(".fixedSize(horizontal: true, vertical: false)")
                && $0.contains(".layoutPriority(ChatRowLocation.hostLayoutPriority)")
                && $0.contains(".lineLimit(")
        }, "主機文字要水平 fixedSize 加較高 priority,窄寬度才不被壓縮")
        // Workspace:緊接在 `Text(verbatim: " · " + location.workspace)` 後的修飾鏈。
        let hit = try #require(row.matches(#"Text(verbatim: " · " + location.workspace)"#).first)
        let chain = row.all.modifierChain(after: hit)
        #expect(chain.contains(".lineLimit(1)"))
        #expect(chain.contains(".truncationMode(.tail)"))
        #expect(chain.contains(".layoutPriority(ChatRowLocation.workspaceLayoutPriority)"))
        #expect(!chain.contains("fixedSize"), "Workspace 不能 fixedSize,否則不會先被截")
    }

    // MARK: 行組成

    @Test("有位置資訊的列是三行:Tab 名稱、主機 · Workspace、預覽;沒有 Agent 短名與用量環")
    func threeLines() {
        let content = ChatRowContent(tab: tab(status: .done))
        #expect(content.lines == [
            .title("修 CSV 匯出"),
            .location(ChatRowLocation(hostName: "Studio", workspace: "ledger")),
            .preview("好,已經改好了"),
        ])
        let flattened = content.lines.map { "\($0)" }.joined()
        #expect(!flattened.contains("Claude"))
    }

    @Test("沒有預覽時只有兩行(不畫空的第三行)")
    func noPreviewNoThirdLine() {
        let content = ChatRowContent(tab: tab(status: .done, preview: .none))
        #expect(content.lines.count == 2)
    }

    @Test("右欄:需要你與工作中是狀態文字取代時間;完成與閒置是「狀態文字 · 時間」(狀態文字次要色)")
    func trailingByStatus() {
        for (status, tone) in [(AgentStatus.blocked, ChatRowContent.StatusTone.needsYou), (.working, .working)] {
            let content = ChatRowContent(tab: tab(status: status))
            #expect(content.statusTone == tone)
            #expect(content.showsStatusText, "\(status)")
            #expect(!content.showsTime, "\(status) 的狀態文字取代時間")
        }
        for status in [AgentStatus.done, .idle, .unknown] {
            let content = ChatRowContent(tab: tab(status: status))
            #expect(content.statusTone == .neutral, "\(status)")
            #expect(content.showsStatusText, "\(status) 也顯示狀態文字")
            #expect(content.showsTime, "\(status) 時間照舊")
            #expect(content.time != nil)
        }
    }

    @Test("完成與閒置的狀態文字用「完成」「閒置」,沒有時間時只有狀態文字")
    func doneIdleStatusWords() {
        #expect(ChatRowContent(tab: tab(status: .done)).statusText == String(localized: AgentStatus.done.title))
        #expect(ChatRowContent(tab: tab(status: .idle)).statusText == String(localized: AgentStatus.idle.title))
        var noTime = ChatRowContent(tab: tab(status: .done))
        noTime.time = nil
        #expect(noTime.showsStatusText)
        #expect(!noTime.showsTime)
    }

    @Test("右欄版面(原始碼守門):狀態文字不被截(fixedSize、較高 priority),時間一行、尾端先被截")
    func trailingColumnLayoutIsLocked() throws {
        let row = try SourceScan.file("ChatRowView.swift")
        let status = try #require(row.matches("Text(verbatim: statusText)").first)
        let statusChain = row.all.modifierChain(after: status)
        #expect(statusChain.contains(".fixedSize(horizontal: !isStacked, vertical: false)"))
        #expect(statusChain.contains(".layoutPriority(1)"))
        let time = try #require(row.matches("Text(time.text())").first)
        let timeChain = row.all.modifierChain(after: time)
        #expect(timeChain.contains(".lineLimit(1)"))
        #expect(timeChain.contains(".truncationMode(.tail)"))
        #expect(!timeChain.contains("fixedSize"))
    }

    @Test("VoiceOver 句子仍念出 Agent 名稱、完整主機與 Workspace、狀態")
    @MainActor
    func voiceOverKeepsAgentName() {
        let text = ChatRowView.accessibilityText(tab(status: .blocked, host: "ray-mac-mini-2025", workspace: "ledger"))
        #expect(text.contains("Claude"))
        #expect(text.contains("ray-mac-mini-2025"))
        #expect(text.contains("ledger"))
        #expect(text.contains(String(localized: AgentStatus.blocked.title)))
    }

    // MARK: 狀態色

    @Test("需要你的深橙狀態文字色:一般對比 ≥ 4.5:1、增加對比 ≥ 7:1")
    func needsYouColorReadable() {
        AccessibleColorsTests.expectReadable(AccessibleColors.statusNeedsYou)
    }

    @Test("工作中的狀態文字直接用主色(AccentColor):淺色對白底與深色對黑底、各實際背景 ≥ 4.5:1")
    func workingUsesAccentReadable() throws {
        let accent = try AccentColorTests.accentColorAsset()
        for background in AccessibleColorsTests.lightSecondaryBackgrounds {
            #expect(accent.light.contrastRatio(with: background) >= 4.5, "淺色主色對 \(background)")
        }
        for background in AccessibleColorsTests.darkSecondaryBackgrounds {
            #expect(accent.dark.contrastRatio(with: background) >= 4.5, "深色主色對 \(background)")
        }
    }

    @Test("需要你的色值與設計稿 A2 一致(淺 #9A4A00、深 #FFB35C);工作中不另設色票")
    func statusColorsMatchDesign() throws {
        #expect(AccessibleColors.statusNeedsYou.light == ThemeColor(red: 0x9A, green: 0x4A, blue: 0x00))
        #expect(AccessibleColors.statusNeedsYou.dark == ThemeColor(red: 0xFF, green: 0xB3, blue: 0x5C))
        let accent = try AccentColorTests.accentColorAsset()
        #expect(accent.light == ThemeColor(red: 0x0B, green: 0x7A, blue: 0x5C))
        #expect(accent.dark == ThemeColor(red: 0x3C, green: 0xCF, blue: 0x9E))
    }

    // MARK: 篩選圖示

    @Test("聊天 tab 的右上圖示是篩選圖示,篩選某台主機時實心;檔案與流量維持電腦圖示")
    func filterSymbol() {
        let all = TopBarHostScope(filteredHostName: nil)
        let one = TopBarHostScope(filteredHostName: "Studio Mac")
        #expect(all.symbolName(for: .chats) == "line.3.horizontal.decrease.circle")
        #expect(one.symbolName(for: .chats) == "line.3.horizontal.decrease.circle.fill")
        for tabKind in [TopLevelTab.files, .traffic] {
            #expect(all.symbolName(for: tabKind) == "desktopcomputer")
            #expect(one.symbolName(for: tabKind) == "desktopcomputer")
        }
        #expect(TopBarHostScope.selected(hostName: "Studio Mac").symbolName(for: .files) == "desktopcomputer")
    }
}
