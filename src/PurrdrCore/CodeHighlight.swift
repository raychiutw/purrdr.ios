import Foundation

/// 程式碼上色的語意種類(#769);顏色由畫面層依深淺色與對比決定。
public enum CodeTokenKind: Sendable, Equatable {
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

    public static func normalizedLanguage(_ info: String?) -> String? {
        nil
    }

    /// 上色前的檢查;回傳 nil 表示可以送去上色。
    public static func skipReason(language: String?, text: String) -> CodePlainReason? {
        .failed
    }

    /// 把 highlight.js 的 HTML 輸出轉成同色段;還原的純文字與 `source` 不同就視為失敗。
    public static func outcome(source: String, html: String) -> CodeHighlightOutcome {
        .plain(.failed)
    }
}
