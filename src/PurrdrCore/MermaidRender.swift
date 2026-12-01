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
        struct Payload: Decodable {
            var svg: String?
            var error: String?
            var code: String?
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(json.utf8)) else {
            self = .rejected(code: nil, message: "unreadable reply")
            return
        }
        if let svg = payload.svg {
            self = .rendered(svg: svg)
        } else {
            self = .rejected(code: payload.code, message: payload.error ?? "empty reply")
        }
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
        language?.trimmingCharacters(in: .whitespaces).lowercased() == "mermaid"
    }

    /// 不必執行 pele 就知道畫不出來的情況。
    public static func precheck(_ source: String) -> MermaidFailure? {
        if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .empty }
        if source.count > maxCharacters { return .tooLarge(limit: maxCharacters) }
        return nil
    }

    /// pele 回覆 → 繪製結果。
    public static func outcome(for reply: MermaidEngineReply) -> MermaidRenderOutcome {
        switch reply {
        case .rendered(let svg):
            do {
                return .drawing(try MermaidDrawing.parse(svg: svg))
            } catch .requiresWebFallback {
                do {
                    return .webSnapshot(svg: svg, size: try MermaidDrawing.declaredSize(svg: svg))
                } catch {
                    return .failed(.undrawable(error))
                }
            } catch {
                return .failed(.undrawable(error))
            }
        case .rejected(let code, let message):
            switch code {
            case "syntax", "semantic": return .failed(.syntax(message))
            case "unsupported-diagram": return .failed(.unsupportedDiagram)
            case "limit": return .failed(.limitExceeded)
            default: return .failed(.engineError(message))
            }
        case .timedOut:
            return .failed(.timedOut)
        case .unavailable:
            return .failed(.engineUnavailable)
        }
    }
}

/// 原始碼 → 繪製結果的快取(有上限，先進先出);列被重用時能同步拿到結果，高度不跳。
public final class MermaidOutcomeCache: Sendable {
    public let limit: Int
    private let storage = Mutex<(outcomes: [String: MermaidRenderOutcome], order: [String])>(([:], []))

    /// 建立快取。
    public init(limit: Int) {
        self.limit = limit
    }

    /// 已算過的結果。
    public func outcome(for source: String) -> MermaidRenderOutcome? {
        storage.withLock { $0.outcomes[source] }
    }

    /// 存入結果。
    public func store(_ outcome: MermaidRenderOutcome, for source: String) {
        storage.withLock { state in
            if state.outcomes.updateValue(outcome, forKey: source) == nil {
                state.order.append(source)
            }
            while state.order.count > limit {
                state.outcomes[state.order.removeFirst()] = nil
            }
        }
    }
}

extension MermaidPalette {
    /// WebKit 快照用的 CSS 變數宣告(`--pele-名稱:顏色;`,依名稱排序)。
    public var cssVariables: String {
        tokens.sorted { $0.key < $1.key }.map { name, color in
            "--pele-\(name):\(Self.cssColor(color));"
        }.joined()
    }

    private static func cssColor(_ color: MermaidRGBA) -> String {
        let channels = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
        if color.alpha >= 1 {
            return "#" + channels.map { String(format: "%02x", $0) }.joined()
        }
        return "rgba(\(channels[0]),\(channels[1]),\(channels[2]),\(color.alpha))"
    }
}
