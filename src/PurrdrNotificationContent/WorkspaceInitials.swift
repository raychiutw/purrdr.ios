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

/// 即時動態與小工具的 Agent 頭像:字母與底色(小工具不能帶核心,所以這裡是顯示用對照表;
/// 與 `AgentCatalog` 的頭像一致由測試守住)。
public struct AgentAvatarStyle: Equatable, Sendable {
    public var letter: String
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    private static let table: [String: AgentAvatarStyle] = [
        "claude": AgentAvatarStyle(letter: "C", red: 0x8A, green: 0x5A, blue: 0x48),
        "codex": AgentAvatarStyle(letter: "X", red: 0x6B, green: 0x62, blue: 0x58),
        "agy": AgentAvatarStyle(letter: "A", red: 0x4A, green: 0x5F, blue: 0x86),
    ]

    public static func style(forAgent code: String) -> AgentAvatarStyle {
        table[code] ?? AgentAvatarStyle(letter: code.first.map { String($0).uppercased() } ?? "?", red: 0x5A, green: 0x5A, blue: 0x5F)
    }
}

extension LiveActivityRow {
    /// 這一列頭像裡的字(Workspace 縮寫,依規則退回)。
    public var avatarInitials: String {
        WorkspaceInitials.make(workspace: workspace, tab: tab, agentLetter: AgentAvatarStyle.style(forAgent: agent).letter)
    }
}
