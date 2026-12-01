import Foundation
import Synchronization

/// Mermaid 畫不出來的原因(#771);畫面顯示原始碼加上這個原因。
public enum MermaidFailure: Sendable, Equatable {
    case empty
    case tooLarge(limit: Int)
    case timedOut
    /// pele 的語法或語意錯誤，附 pele 的說明(含行號與指示位置)。
    case syntax(String)
    case unsupportedDiagram
    /// pele 的大小上限(節點、邊或輸出太多)。
    case limitExceeded
    /// JavaScript 例外或讀不懂的回覆。
    case engineError(String)
    case engineUnavailable
    /// SVG 含自製繪製器不支援的內容。
    case undrawable(MermaidSVGError)
}

/// 一段 Mermaid 原始碼的繪製結果。
public enum MermaidRenderOutcome: Sendable, Equatable {
    case drawing(MermaidDrawing)
    /// 含 `foreignObject`:改用 WebKit 快照,`size` 是 SVG 的顯示大小。
    case webSnapshot(svg: String, size: MermaidSize)
    case failed(MermaidFailure)
}

/// JavaScriptCore 執行 pele 的回覆。
public enum MermaidEngineReply: Sendable, Equatable {
    case rendered(svg: String)
    /// pele 丟出的錯誤:`code` 是 PeleError 的 code(`syntax`、`semantic`、`unsupported-diagram`、`limit`),其他例外為 `nil`。
    case rejected(code: String?, message: String)
    case timedOut
    case unavailable

    /// 解讀包裝函式回傳的 JSON:`{"svg":...}` 或 `{"error":...,"code":...}`。
    public init(json: String) {
        self = .unavailable
    }
}

/// pele measurer 回呼的樣式位元(pele `text/measurer` 的 `Style`)。
public struct MermaidTextStyle: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let bold = MermaidTextStyle(rawValue: 1)
    public static let italic = MermaidTextStyle(rawValue: 2)
    public static let monospaced = MermaidTextStyle(rawValue: 4)
}

/// 判斷哪些程式碼區塊要畫成圖，以及 pele 回覆對應到哪種結果。
public enum MermaidRender {
    /// 超過就不畫(pele 也有自己的上限;先擋下避免背景執行太久)。
    public static let maxCharacters = 20_000

    /// 程式碼區塊的語言標記是 `mermaid`。
    public static func isMermaid(language: String?) -> Bool {
        false
    }

    /// 不必執行 pele 就知道畫不出來的情況。
    public static func precheck(_ source: String) -> MermaidFailure? {
        nil
    }

    /// pele 回覆 → 繪製結果。
    public static func outcome(for reply: MermaidEngineReply) -> MermaidRenderOutcome {
        .failed(.engineUnavailable)
    }
}

/// 原始碼 → 繪製結果的快取(有上限，先進先出);列被重用時能同步拿到結果，高度不跳。
public final class MermaidOutcomeCache: Sendable {
    public let limit: Int

    /// 建立快取。
    public init(limit: Int) {
        self.limit = limit
    }

    /// 已算過的結果。
    public func outcome(for source: String) -> MermaidRenderOutcome? {
        nil
    }

    /// 存入結果。
    public func store(_ outcome: MermaidRenderOutcome, for source: String) {}
}

extension MermaidPalette {
    /// WebKit 快照用的 CSS 變數宣告(`--pele-名稱:顏色;`,依名稱排序)。
    public var cssVariables: String {
        ""
    }
}
