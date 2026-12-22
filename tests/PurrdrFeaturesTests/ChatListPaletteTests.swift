import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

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

    /// 分配規則不變(每個 Agent 種類固定一色):棕=Claude、藍=Gemini／Antigravity、紫紅=opencode、紫=Copilot,
    /// 暖灰的 Codex 改用剩下的綠,沒有專屬配色的種類是石板灰(與終端機同)。
    @Test("頭像色依 Agent 種類取 avatar token", arguments: [
        (AgentID.claude, PaletteToken.avatar1), (.gemini, .avatar2), (.agy, .avatar2), (.codex, .avatar3),
        (.copilot, .avatar4), (.opencode, .avatar5), (.kimi, .avatar6), (.other("shell"), .avatar6),
    ])
    func avatarTokens(kind: AgentID, token: PaletteToken) {
        #expect(AgentKindAvatarStyle(kind: kind).token == token)
    }

    @Test("只有終端機的 Tab 用 avatar-6")
    func terminalAvatarToken() {
        #expect(AgentKindAvatarStyle.terminalToken == .avatar6)
    }

    @Test("列底是 surface-list;寬視窗選取列用 page(淺色深色都與列底分得開)")
    func rowSurfaces() {
        #expect(ChatListRowSurface.token(isSelected: false) == .surfaceList)
        #expect(ChatListRowSurface.token(isSelected: true) == .page)
        for isDark in [false, true] {
            #expect(PaletteToken.page.values.value(isDark: isDark, highContrast: false)
                    != PaletteToken.surfaceList.values.value(isDark: isDark, highContrast: false))
        }
    }

    /// `listRowBackground` 要加在列或區段上才有效(加在 `List` 上沒有作用,系統會畫預設的卡片底)。
    @Test("聊天列表的內容整組套 surface-list,載入骨架也是")
    func chatListAppliesRowSurface() throws {
        let list = try SourceScan.file("AgentListView.swift")
        #expect(list.matches(".chatListRowSurface()").count == 3, "寬視窗、窄視窗與載入骨架三處")
    }
}
