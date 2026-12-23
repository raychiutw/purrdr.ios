import PurrdrCore
import PurrdrNotificationContent

/// Agent 種類頭像(#103、#1558):底色取色票 `avatar-1…6`(分配在 `AgentAvatarStyle`)與白色字母。
struct AgentKindAvatarStyle {
    var letter: String
    var fill: WhiteTextFill

    var token: PaletteToken { fill.token }
    var palette: ContrastPalette { token.values }

    static let terminalFill = WhiteTextFill.avatar6
    static var terminalToken: PaletteToken { terminalFill.token }
    static var terminalPalette: ContrastPalette { terminalToken.values }

    init(kind: AgentID) {
        let presentation = AgentCatalog.profile(for: kind).presentation
        let avatar = presentation.avatar
        // 沒有專屬字母的種類：顯示名首字母。
        letter = AgentAvatarStyle.resolveLetter(avatar.letter, displayName: presentation.displayName)
        fill = .avatar(slot: avatar.paletteSlot)
    }
}
