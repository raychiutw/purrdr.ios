import Foundation

/// 程式碼上色的語意種類(#769);顏色由畫面層依深淺色與對比決定。
public enum CodeTokenKind: CaseIterable, Sendable, Equatable {
    case keyword, string, comment, number, type, function, attribute, meta, literal, variable, builtIn
}

/// 一段同色的文字;`kind` 為 nil 表示預設前景色。
public struct CodeHighlightSegment: Sendable, Equatable {
    public var text: String
    public var kind: CodeTokenKind?

    public init(text: String, kind: CodeTokenKind?) {
        self.text = text
        self.kind = kind
    }
}

/// 為什麼沒有上色(內容一律照原文顯示)。
public enum CodePlainReason: Sendable, Equatable {
    case noLanguage, tooLarge, unsupportedLanguage, failed
}

public enum CodeHighlightOutcome: Sendable, Equatable {
    case highlighted([CodeHighlightSegment])
    case plain(CodePlainReason)
}

/// 程式碼上色的純邏輯(#769):highlight.js 輸出的 HTML 轉成同色文字段、語言名稱整理與大小上限。
public enum CodeHighlight {
    /// 超過就不上色,避免長輸出拖慢列表。
    public static let maxCharacters = 20_000

    /// 語言名稱整理:只取第一個詞、轉小寫、去掉 `language-` 前綴。
    public static func normalizedLanguage(_ info: String?) -> String? {
        guard let word = info?.split(whereSeparator: \.isWhitespace).first else { return nil }
        var name = word.lowercased()
        if name.hasPrefix("language-") { name.removeFirst("language-".count) }
        return name.isEmpty ? nil : name
    }

    /// 上色前的檢查;回傳 nil 表示可以送去上色。
    public static func skipReason(language: String?, text: String) -> CodePlainReason? {
        guard normalizedLanguage(language) != nil else { return .noLanguage }
        return text.utf16.count > maxCharacters ? .tooLarge : nil
    }

    /// 把 highlight.js 的 HTML 輸出轉成同色段;還原的純文字與 `source` 不同就視為失敗。
    public static func outcome(source: String, html: String) -> CodeHighlightOutcome {
        guard let segments = parse(html), segments.map(\.text).joined() == source else { return .plain(.failed) }
        return .highlighted(segments)
    }

    private static let entities: [String: Character] = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#x27;": "'", "&#39;": "'"]

    /// 只認 `<span class="…">`、`</span>` 與 highlight.js 會產生的跳脫字元;其餘標籤視為失敗。
    private static func parse(_ html: String) -> [CodeHighlightSegment]? {
        var segments: [CodeHighlightSegment] = []
        var kindStack: [CodeTokenKind?] = []
        var buffer = ""
        func flush() {
            guard !buffer.isEmpty else { return }
            let kind = kindStack.last ?? nil
            if let last = segments.last, last.kind == kind {
                segments[segments.count - 1].text += buffer
            } else {
                segments.append(CodeHighlightSegment(text: buffer, kind: kind))
            }
            buffer = ""
        }
        var index = html.startIndex
        while index < html.endIndex {
            let character = html[index]
            if character == "<" {
                guard let close = html[index...].firstIndex(of: ">") else { return nil }
                let tag = html[html.index(after: index)..<close]
                flush()
                if tag == "/span" {
                    guard !kindStack.isEmpty else { return nil }
                    kindStack.removeLast()
                } else if tag.hasPrefix("span class=\""), tag.hasSuffix("\"") {
                    let classes = tag.dropFirst("span class=\"".count).dropLast()
                    // 沒有對應種類的 span 沿用外層顏色。
                    kindStack.append(kind(forClasses: String(classes)) ?? kindStack.last ?? nil)
                } else {
                    return nil
                }
                index = html.index(after: close)
            } else if character == "&", let semicolon = html[index...].prefix(8).firstIndex(of: ";"),
                      let decoded = entities[String(html[index...semicolon])] {
                buffer.append(decoded)
                index = html.index(after: semicolon)
            } else {
                buffer.append(character)
                index = html.index(after: index)
            }
        }
        guard kindStack.isEmpty else { return nil }
        flush()
        return segments
    }

    /// highlight.js 的 class(`hljs-title function_`)對應到種類;認不得的回 nil。
    static func kind(forClasses classes: String) -> CodeTokenKind? {
        let tokens = classes.split(separator: " ").map(String.init)
        guard let scope = tokens.first(where: { $0.hasPrefix("hljs-") })?.dropFirst("hljs-".count) else { return nil }
        switch scope {
        case "keyword", "selector-tag", "doctag", "name": return .keyword
        case "string", "regexp", "template-tag", "addition": return .string
        case "comment", "quote": return .comment
        case "number": return .number
        case "literal", "symbol", "bullet": return .literal
        case "type": return .type
        case "title", "section":
            return tokens.contains("class_") ? .type : .function
        case "built_in": return .builtIn
        case "attr", "attribute", "property", "selector-class", "selector-id", "selector-attr", "selector-pseudo": return .attribute
        case "meta": return .meta
        case "variable", "template-variable": return .variable
        default: return nil
        }
    }
}
