import Foundation

/// 頭像裡的 Workspace 縮寫(#1501):聊天列、即時動態、桌面小工具共用。
///
/// 放在無依賴的 target,app 與 widget extension 都能用。規則:
/// - 中文(含日韓文字):第一個字。
/// - 多個英文單字:前兩個單字的首字母大寫;分隔是空白、`-`、`_`、`.`、大小寫交界(`weatherApp`)。
/// - 一個英文單字:前兩個字母,首字大寫。只有一個字母就是那一個字母。
/// - 開頭是數字或符號:跳過,從第一個字母或中文字開始。
/// - 都沒有字母:退回 Tab 名稱的第一個字;再沒有就用 Agent 種類的字母。
public enum WorkspaceInitials {
    public static func make(workspace: String?, tab: String?, agentLetter: String) -> String {
        if let text = initials(of: workspace) { return text }
        if let first = firstLetter(of: tab) { return String(first).uppercased() }
        return agentLetter
    }

    private static func initials(of text: String?) -> String? {
        let words = words(in: text ?? "")
        guard let first = words.first, let head = first.first else { return nil }
        if isCJK(head) { return String(head) }
        if words.count >= 2 {
            return words.prefix(2).compactMap(\.first).map { String($0).uppercased() }.joined()
        }
        let letters = Array(first.prefix(2))
        return String(letters[0]).uppercased() + String(letters.dropFirst())
    }

    private static func firstLetter(of text: String?) -> Character? {
        text?.first(where: \.isLetter)
    }

    /// 切成單字;每個單字開頭的數字與符號去掉,沒有字母的單字丟掉。
    private static func words(in text: String) -> [String] {
        var raw: [String] = []
        var current = ""
        var previous: Character?
        for character in text {
            let isSeparator = !(character.isLetter || character.isNumber)
            if isSeparator {
                raw.append(current)
                current = ""
            } else {
                if let previous, previous.isLowercase, character.isUppercase {
                    raw.append(current)
                    current = ""
                }
                current.append(character)
            }
            previous = isSeparator ? nil : character
        }
        raw.append(current)
        return raw.compactMap { word in
            let trimmed = word.drop(while: { !$0.isLetter })
            return trimmed.isEmpty ? nil : String(trimmed)
        }
    }

    private static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            scalar.properties.isIdeographic
                || (0x3040...0x30FF).contains(scalar.value)
                || (0xAC00...0xD7AF).contains(scalar.value)
        }
    }
}

/// 頭像的色票槽位,對到 `avatar-1…6`。
public enum AgentAvatarSlot: Int, CaseIterable, Sendable {
    case slot1 = 1, slot2, slot3, slot4, slot5, slot6
}

/// Agent 頭像的字母與色票編號:**唯一來源**(核心的 `AgentCatalog`、聊天列、即時動態與小工具都引用這裡)。
/// 放在無依賴的 target,小工具 extension 才拿得到;顏色在 `PurrdrDesign` 的表格,依 `paletteSlot` 取。
public struct AgentAvatarStyle: Equatable, Sendable {
    /// 專屬字母;`nil` 時取顯示名稱的首字母(見 `resolveLetter`)。
    public var letter: String?
    /// 色票 `avatar-1…6` 的編號(#1558);小工具與即時動態用同一組。
    public var paletteSlot: AgentAvatarSlot

    public init(letter: String?, paletteSlot: AgentAvatarSlot = .slot6) {
        self.letter = letter
        self.paletteSlot = paletteSlot
    }

    public static let claude = AgentAvatarStyle(letter: "C", paletteSlot: .slot1)
    public static let codex = AgentAvatarStyle(letter: "X", paletteSlot: .slot4)
    public static let gemini = AgentAvatarStyle(letter: "G", paletteSlot: .slot2)
    public static let opencode = AgentAvatarStyle(letter: "O", paletteSlot: .slot5)
    public static let copilot = AgentAvatarStyle(letter: "P", paletteSlot: .slot3)
    public static let antigravity = AgentAvatarStyle(letter: "A", paletteSlot: .slot2)
    /// 沒有專屬配色的種類:中性色。
    public static let neutral = AgentAvatarStyle(letter: nil)

    /// 頭像字母的組法(唯一一份):專屬字母,沒有就取顯示名稱首字母大寫,再沒有是 `?`。
    public static func resolveLetter(_ letter: String?, displayName: String?) -> String {
        letter ?? displayName?.first.map { String($0).uppercased() } ?? "?"
    }

    /// 小工具用:依 Agent 種類代號(正式名稱或別名)查。不認得的是中性色;每個 `AgentID` 的頭像由測試對照。
    public static func style(forAgent code: String) -> AgentAvatarStyle {
        AgentNames.avatarStyles[AgentNames.canonical(code)] ?? .neutral
    }

    /// 頭像字母(沒有專屬字母時取代號首字母,與核心取顯示名稱首字母一致由測試守住)。
    public static func letter(forAgent code: String) -> String {
        resolveLetter(style(forAgent: code).letter, displayName: AgentNames.canonical(code))
    }
}

extension LiveActivityRow {
    /// 這一列頭像裡的字(Workspace 縮寫,依規則退回)。
    public var avatarInitials: String {
        WorkspaceInitials.make(workspace: workspace, tab: tab, agentLetter: AgentAvatarStyle.letter(forAgent: agent))
    }
}
