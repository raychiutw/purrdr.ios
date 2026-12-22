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

/// Agent 頭像的字母與底色:**唯一來源**(核心的 `AgentCatalog`、聊天列、即時動態與小工具都引用這裡)。
/// 放在無依賴的 target,小工具 extension 才拿得到;只放 RGB 值,畫面層再轉成顏色。
public struct AgentAvatarStyle: Equatable, Sendable {
    public struct RGB: Equatable, Hashable, Sendable {
        public var red: UInt8
        public var green: UInt8
        public var blue: UInt8
        public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
            self.red = red
            self.green = green
            self.blue = blue
        }
    }

    /// 專屬字母;`nil` 時取顯示名稱的首字母(見 `resolveLetter`)。
    public var letter: String?
    public var normal: RGB
    /// 「增加對比」時的底色(更深)。
    public var highContrast: RGB
    /// app 內頭像用的色票 `avatar-1…6` 編號(#1558);`normal`／`highContrast` 是即時動態與小工具仍在用的底色。
    public var paletteSlot: Int

    public init(letter: String?, normal: RGB, highContrast: RGB, paletteSlot: Int = 6) {
        self.letter = letter
        self.normal = normal
        self.highContrast = highContrast
        self.paletteSlot = paletteSlot
    }

    public static let claude = AgentAvatarStyle(letter: "C", normal: RGB(0x8A, 0x5A, 0x48), highContrast: RGB(0x6D, 0x47, 0x39), paletteSlot: 1)
    public static let codex = AgentAvatarStyle(letter: "X", normal: RGB(0x6B, 0x62, 0x58), highContrast: RGB(0x55, 0x4E, 0x46), paletteSlot: 4)
    public static let gemini = AgentAvatarStyle(letter: "G", normal: RGB(0x4A, 0x5F, 0x86), highContrast: RGB(0x3E, 0x50, 0x71), paletteSlot: 2)
    public static let opencode = AgentAvatarStyle(letter: "O", normal: RGB(0x8A, 0x4F, 0x66), highContrast: RGB(0x6D, 0x3A, 0x4F), paletteSlot: 5)
    public static let copilot = AgentAvatarStyle(letter: "P", normal: RGB(0x6A, 0x58, 0x84), highContrast: RGB(0x58, 0x49, 0x6E), paletteSlot: 3)
    public static let antigravity = AgentAvatarStyle(letter: "A", normal: RGB(0x4A, 0x5F, 0x86), highContrast: RGB(0x3E, 0x50, 0x71), paletteSlot: 2)
    /// 沒有專屬配色的種類:中性色。
    public static let neutral = AgentAvatarStyle(letter: nil, normal: RGB(0x5A, 0x5A, 0x5F), highContrast: RGB(0x50, 0x50, 0x55))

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
