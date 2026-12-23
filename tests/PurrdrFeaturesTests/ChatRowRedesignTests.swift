import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrDesign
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
        tab.location = SpacesTab.Location(hostName: host, workspaceID: "w1", workspace: workspace)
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
        let time = try #require(row.matches("Text(verbatim: timeText)").first)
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

    @Test("需要你的深橙狀態文字色:對清單列底一般對比 ≥ 4.5:1、增加對比 ≥ 7:1")
    func needsYouColorReadable() {
        Self.expectReadableOnList(.statusNeedsYou)
    }

    @Test("工作中的狀態文字是 status-working:淺色深一階的綠,對清單列底 ≥ 4.5:1、增加對比 ≥ 7:1(深色增加對比是主色高對比值)")
    func workingColorReadable() {
        Self.expectReadableOnList(.statusWorking)
        #expect(PaletteToken.statusWorking.values.dark == ThemeColor(BrandColor.dark))
    }

    static func expectReadableOnList(_ token: PaletteToken) {
        for isDark in [false, true] {
            for highContrast in [false, true] {
                let ratio = token.values.value(isDark: isDark, highContrast: highContrast)
                    .contrastRatio(with: PaletteToken.surfaceList.values.value(isDark: isDark, highContrast: highContrast))
                #expect(ratio >= (highContrast ? 7 : 4.5), "\(token.rawValue) 深色 \(isDark) 高對比 \(highContrast):\(ratio)")
            }
        }
    }

    @Test("需要你的色值與設計稿 A2 一致(淺 #9A4A00、深 #FFB35C);主色本身不變")
    func statusColorsMatchDesign() throws {
        #expect(PaletteToken.statusNeedsYou.values.light == ThemeColor(red: 0x9A, green: 0x4A, blue: 0x00))
        #expect(PaletteToken.statusNeedsYou.values.dark == ThemeColor(red: 0xFF, green: 0xB3, blue: 0x5C))
        let accent = try AccentColorTests.accentColorAsset()
        #expect(accent.light == ThemeColor(BrandColor.light))
        #expect(accent.dark == ThemeColor(BrandColor.dark))
    }

    // MARK: 篩選圖示

    @Test("聊天 tab 的右上圖示是無圓框的篩選圖示,篩選某台主機時變主色;檔案與流量維持電腦圖示")
    func filterSymbol() {
        let all = TopBarHostScope(filteredHostName: nil)
        let one = TopBarHostScope(filteredHostName: "Studio Mac")
        #expect(all.symbolName(for: .chats) == "line.3.horizontal.decrease")
        #expect(one.symbolName(for: .chats) == "line.3.horizontal.decrease")
        #expect(!all.tintsSymbol(for: .chats))
        #expect(one.tintsSymbol(for: .chats))
        #expect(!one.tintsSymbol(for: .files))
        for tabKind in [TopLevelTab.files, .traffic] {
            #expect(all.symbolName(for: tabKind) == "desktopcomputer")
            #expect(one.symbolName(for: tabKind) == "desktopcomputer")
        }
        #expect(TopBarHostScope.selected(hostName: "Studio Mac").symbolName(for: .files) == "desktopcomputer")
    }
}
