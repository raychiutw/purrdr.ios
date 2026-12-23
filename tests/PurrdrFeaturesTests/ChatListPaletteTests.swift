import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing
@testable import PurrdrDesign

/// 聊天列表依色票重畫(#1558):列底、狀態色、頭像色的對應;畫面不直接用色由 `PaletteColorUsageTests` 守。
@Suite("聊天列表色票")
struct ChatListPaletteTests {
    @Test("狀態色對應:需要你、工作中、完成與閒置、錯誤各讀自己的 token", arguments: [
        (StatusTone.attention, PaletteToken.statusNeedsYou), (.accent, .statusWorking),
        (.neutral, .statusIdle), (.error, .destructive),
    ])
    func toneTokens(tone: StatusTone, token: PaletteToken) {
        #expect(tone.paletteToken == token)
    }

    @Test("聊天列右側狀態文字:需要你與工作中讀狀態 token,其餘是次要文字", arguments: [
        (ChatRowContent.StatusTone.needsYou, PaletteToken.statusNeedsYou), (.working, .statusWorking), (.neutral, .inkSecondary),
    ])
    func rowStatusTextTokens(tone: ChatRowContent.StatusTone, token: PaletteToken) {
        #expect(ChatRowView.statusToken(for: tone) == token)
    }

    /// 分配規則不變(每個 Agent 種類固定一色):棕=Claude、藍=Gemini／Antigravity、紫紅=opencode、紫=Codex、
    /// 綠=Copilot(Codex 不用綠,淺色會和「工作中」混在一起),沒有專屬配色的種類是石板灰(與終端機同)。
    @Test("頭像色依 Agent 種類取 avatar token", arguments: [
        (AgentID.claude, PaletteToken.avatar1), (.gemini, .avatar2), (.agy, .avatar2), (.codex, .avatar4),
        (.copilot, .avatar3), (.opencode, .avatar5), (.kimi, .avatar6), (.other("shell"), .avatar6),
    ])
    func avatarTokens(kind: AgentID, token: PaletteToken) {
        #expect(AgentKindAvatarStyle(kind: kind).token == token)
    }

    @Test("主要種類的頭像底色互不相同,也都不是「工作中」的色", arguments: [false, true])
    func mainAvatarColorsAreDistinct(isDark: Bool) {
        let tokens = [AgentID.claude, .codex, .agy].map { AgentKindAvatarStyle(kind: $0).token } + [AgentKindAvatarStyle.terminalToken]
        let colors = tokens.map { $0.values.value(isDark: isDark, highContrast: false) }
        for (index, color) in colors.enumerated() {
            #expect(!colors[(index + 1)...].contains(color), "\(tokens[index].rawValue) 與別的主要種類同色")
            #expect(color != PaletteToken.statusWorking.values.value(isDark: isDark, highContrast: false),
                    "\(tokens[index].rawValue) 與「工作中」同色")
        }
    }

    @Test("只有終端機的 Tab 用 avatar-6")
    func terminalAvatarToken() {
        #expect(AgentKindAvatarStyle.terminalToken == .avatar6)
    }

    @Test("白字只由白字底的型別給出,清單就是色票裡所有的白字底")
    func whiteTextFills() {
        #expect(WhiteTextFill.all.map(\.token) == PaletteToken.allCases.filter { $0.role == .whiteTextFill })
    }

    /// 頁面底在 sheet、多工視窗(elevated)時系統提亮;淺色沒有 elevated 值。
    private static func pageColors(_ appearance: PaletteTests.Appearance) -> [ThemeColor] {
        let base = appearance.value(of: Token.page.values)
        switch appearance {
        case .light, .lightHighContrast: return [base]
        case .dark: return [base, ThemeColor(red: 0x1C, green: 0x1C, blue: 0x1E)]
        case .darkHighContrast: return [base, ThemeColor(red: 0x24, green: 0x24, blue: 0x26)]
        }
    }

    @Test("寬視窗選取列有自己的 token,四種外觀(含 elevated)對列底分得出", arguments: PaletteTests.Appearance.allCases)
    func rowSurfaces(appearance: PaletteTests.Appearance) {
        #expect(surfaceStyle(for: .listRow, on: .groupedList, in: .groupedList).fill == .surfaceList)
        #expect(surfaceStyle(for: .selectedRow, on: .groupedList, in: .groupedList).fill == .surfaceSelected)
        for elevated in [false, true] {
            let selected = PaletteTests.value(.surfaceSelected, appearance, elevated: elevated)
            var others = [PaletteTests.value(.surfaceList, appearance, elevated: elevated)]
            // 選取列在卡片裡:淺色增加對比(卡片是白的)與 sheet 層次只需要對列底分得出,不必對頁面底。
            if !elevated && appearance != .lightHighContrast { others.append(PaletteTests.value(.page, appearance, elevated: false)) }
            for other in others {
                let ratio = selected.contrastRatio(with: other)
                #expect(ratio >= 1.1, "\(appearance) elevated=\(elevated) 選取底 \(selected) 對 \(other) 只有 \(ratio)")
            }
        }
    }

    @Test("增加對比時一般列與頁面底靠分隔線分得出", arguments: [PaletteTests.Appearance.lightHighContrast, .darkHighContrast])
    func rowsSeparableInHighContrast(appearance: PaletteTests.Appearance) {
        let ratio = appearance.value(of: PaletteToken.separator.values)
            .contrastRatio(with: appearance.value(of: Token.surfaceList.values))
        #expect(ratio >= 2, "\(appearance) 分隔線對列底只有 \(ratio)")
    }

    @Test("版面圖的 Agent 與終端機方塊分得出,框線在頁面與 sheet 上看得到", arguments: PaletteTests.Appearance.allCases)
    func layoutBlocks(appearance: PaletteTests.Appearance) {
        let agent = appearance.value(of: LayoutBlockSurface.agent.token.values)
        let terminal = appearance.value(of: LayoutBlockSurface.terminal.token.values)
        #expect(agent.contrastRatio(with: terminal) >= (appearance == .light || appearance == .lightHighContrast ? 1.05 : 1.15),
                "\(appearance) Agent \(agent)、終端機 \(terminal)")
        for page in Self.pageColors(appearance) {
            let ratio = appearance.value(of: LayoutBlockSurface.border.values).contrastRatio(with: page)
            #expect(ratio >= 1.3, "\(appearance) 框線對 \(page) 只有 \(ratio)")
        }
        let minimum = appearance.isHighContrast ? 7.0 : 4.5
        #expect(appearance.value(of: PaletteToken.ink.values).contrastRatio(with: agent) >= minimum)
        #expect(appearance.value(of: PaletteToken.inkSecondary.values).contrastRatio(with: terminal) >= minimum)
    }

    /// `listRowBackground` 要加在列或區段上才有效(加在 `List` 上沒有作用,系統會畫預設的卡片底)。
    @Test("聊天列表的內容整組套清單列底,載入骨架也是")
    func chatListAppliesRowSurface() throws {
        let list = try SourceScan.file("AgentListView.swift")
        #expect(list.matches(".listRow()").count == 3, "寬視窗、窄視窗與載入骨架三處")
    }
}
