import Foundation
import Testing

/// 聊天畫面色彩(#240,HIG 盤點 §16 第 10～13 項):錯誤以系統紅圖示表達、內容層底用系統語意色、使用者泡泡中性、工具紀錄標題不染主色。
@Suite("聊天畫面色彩用法")
struct ChatColorUsageTests {
    private static func features() -> [SourceFile] {
        let files = SourceScan.files(.features)
        #expect(files.count > 10, "找不到 src/PurrdrFeatures 的原始碼")
        return files
    }

    /// `struct <name>` 的宣告(大括號內)。
    private static func declaration(_ name: String, in files: [SourceFile]) -> SourceSlice? {
        for file in files {
            if let found = file.declaration("struct", name) { return found }
        }
        Issue.record("找不到 struct \(name)")
        return nil
    }

    @Test("錯誤不用紅色文字：沒有錯誤文字色 token,錯誤用主要色／次要文字色加系統紅圖示")
    func noErrorTextColor() {
        let found = SourceScan.find(["*errorText*"], in: Self.features())
        #expect(found.isEmpty, "改用 ErrorLabel 或 secondaryText:\n\(SourceScan.report(found))")
    }

    /// 語意色只用系統紅、系統橙(ADR-0011);成功與勾選用主色。
    @Test("不用系統綠：成功與勾選用主色 tint")
    func noSystemGreen() {
        let found = SourceScan.find(["(.green)", "*Color.green"], in: Self.features())
        #expect(found.isEmpty, "改用 .tint:\n\(SourceScan.report(found))")
    }

    /// skill／slash 指令名稱、連結與輸入框的綠色都是主色(tint;#329),不另設綠色票、不用 UIKit 系統綠。
    @Test("指令與輸入框不用系統綠：沒有 skillName 色票、沒有 systemGreen")
    func noSystemGreenForCommands() {
        // 流量圖行動網路的系統綠 token 是唯一例外(使用者 2026-12-18 決定,`DataUsageCellularColor.swift`)。
        let files = Self.features().filter { $0.name != "DataUsageCellularColor.swift" }
        let found = SourceScan.find(["*skillName*", "*systemGreen*", "*systemMint*", "*systemTeal*"], in: files)
        #expect(found.isEmpty, "指令名稱與輸入框元素改用主色 tint:\n\(SourceScan.report(found))")
    }

    /// 錯誤圖示只在 `ErrorLabel`、subagent 狀態圖示(只有圖示、念狀態名)、用量條的偏高警示三角(#389,不是錯誤,依級距上色)與終端機狀態列摘要的警告三角(#931,Claude Code 狀態列的警告,不是 app 的錯誤)與中繼區塊的權杖到期、需要更新、用量偏高提醒(`RelayWarningLabel`,橙色警示,不是錯誤,不該記成錯誤顯示)。
    @Test("錯誤訊息不自組 Label,一律用 ErrorLabel")
    func errorsUseErrorLabel() {
        let allowed: Set<String> = ["ErrorLabel.swift", "DelegationViews.swift", "TerminalStatusBarView.swift", "RelayWarningLabel.swift"]
        let found = SourceScan.find([#""exclamationmark.triangle.fill""#], in: Self.features(), excluding: allowed)
        #expect(found.isEmpty, "改用 ErrorLabel:\n\(SourceScan.report(found))")
    }

    @Test("內容層底色用系統語意色，不拿次要文字色當底")
    func contentBackgroundsUseSystemColors() {
        let found = SourceScan.find(["Color.secondary.opacity("], in: Self.features())
        #expect(found.isEmpty, "改用 .background.secondary 或 .fill.tertiary:\n\(SourceScan.report(found))")
    }

    /// 已確認的使用者泡泡與還沒確認的回音外觀相同。
    @Test("使用者泡泡與回音用中性填色與主要色文字，不用主色填色", arguments: ["UserBubbleView", "EchoBubbleView"])
    func userBubbleIsNeutral(view: String) throws {
        let files = Self.features()
        let bubble = try #require(Self.declaration(view, in: files))
        for prominent in ["*prominentFill*", ".tint*"] {
            #expect(!bubble.contains(prominent), "\(view) 不該用主色:\(prominent)")
        }
        #expect(bubble.contains(".userBubbleFill("), "\(view) 沒有用 userBubbleFill")
        let fill = try #require(files.compactMap { $0.declaration("func", "userBubbleFill") }.first, "找不到 func userBubbleFill")
        #expect(fill.contains(".fill.secondary") && fill.contains("foregroundStyle(.primary)"), "userBubbleFill 不是系統次要填色加主要色文字")
    }

    /// `DisclosureGroup` 的 label 是按鈕，沒指定顏色會被 tint 染成主色。
    @Test("工具紀錄的 Thinking 與工具名稱指定主要色，不被染成主色")
    func toolStepTitlesArePrimary() throws {
        let step = try #require(Self.declaration("ToolStepView", in: Self.features()))
        for title in [#"Label("Thinking""#, "Text(call.name)"] {
            let hit = try #require(step.matches(title).first, "找不到 \(title)")
            #expect(step.modifierChain(after: hit).contains(".foregroundStyle(Color.primary)"), "\(title) 沒有指定主要色")
        }
    }

    /// 停止列(#220)併入狀態色對照表：成功、警告不另設文字色。
    @Test("沒有成功、警告文字色 token:狀態只上在符號，文字用主要色")
    func noStatusTextColors() {
        let found = SourceScan.find(["*successText*", "*warningText*"], in: Self.features())
        #expect(found.isEmpty, "改用 StatusTone 的符號色:\n\(SourceScan.report(found))")
    }

    @Test("停止列結果：符號用 StatusTone,文字是主要色")
    func stopBarResultUsesStatusTone() throws {
        let stopBar = try SourceScan.file("StopBar.swift")
        #expect(stopBar.contains(".foregroundStyle(phase.tone.style)"), "結果符號沒有用 StatusTone")
        #expect(stopBar.contains(".foregroundStyle(Color.primary)"), "結果文字沒有指定主要色")
    }
}
