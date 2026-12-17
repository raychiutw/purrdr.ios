import Foundation

/// session 設定選項的類別(ACP `SessionConfigOption` 的 category):模式、模型、effort(ACP 稱 thought level)。
public enum SessionConfigCategory: Sendable, Equatable, Hashable {
    case mode, model, effort
}

/// 一個 session 設定選項:類別、可選的值與目前值(從 slash 面板解析)。
public struct SessionConfigOption: Sendable, Equatable {
    public let category: SessionConfigCategory
    public let values: [String]
    public let currentIndex: Int?
}

extension SlashPanel {
    /// 這張面板在調的 session 設定:有層級滑桿是 effort,有選項列的是 model(目前只有 `/model`、`/effort` 兩種面板);其他回 `nil`。
    public var sessionConfig: SessionConfigOption? {
        if let slider {
            return SessionConfigOption(category: .effort, values: slider.levels, currentIndex: slider.current)
        }
        guard !options.isEmpty else { return nil }
        return SessionConfigOption(category: .model, values: options.map(\.label), currentIndex: options.firstIndex(where: \.isCurrent))
    }
}

/// Agent 設定檔的畫面組(ADR-0013、#441):從 pane 畫面讀到什麼、能操作什麼。
///
/// 方言是常數表,以 `name` 為身分。
/// 模型、effort、權限模式的目前值與切換不在這裡:一律由主機服務回報與執行(`agent.controls`、`agent.controls.switch`,ADR-0037)。
public struct ScreenDialect: Sendable, Equatable {
    /// slash 面板的畫面格式。
    public enum PanelStyle: Sendable, Equatable {
        /// 頂端 `▔` 分隔、`Esc to cancel` 提示行(Claude Code)。
        case claude
        /// Codex 的面板。
        case codex
    }

    public let name: String
    /// slash 指令開出的面板格式;`nil` 表示不解析面板。
    public let panel: PanelStyle?
    /// 認得 `@` 檔案選擇器(Codex):只能關閉。
    public let detectsFilePicker: Bool
    /// 畫面灰色字的下一步建議(Claude Code)。
    public let readsPromptSuggestions: Bool
    /// 第一則訊息送出後才有對話紀錄(Codex):等待畫面的說明不同。
    public let transcriptStartsAfterFirstMessage: Bool

    /// 讀面板、送面板按鍵:有面板格式。
    public var readsPanels: Bool { panel != nil }

    package init(
        name: String, panel: PanelStyle? = nil, detectsFilePicker: Bool = false,
        readsPromptSuggestions: Bool = false, transcriptStartsAfterFirstMessage: Bool = false
    ) {
        self.name = name
        self.panel = panel
        self.detectsFilePicker = detectsFilePicker
        self.readsPromptSuggestions = readsPromptSuggestions
        self.transcriptStartsAfterFirstMessage = transcriptStartsAfterFirstMessage
    }
}

extension ScreenDialect {
    static let claude = ScreenDialect(
        name: "claude", panel: .claude, readsPromptSuggestions: true
    )
    static let codex = ScreenDialect(
        name: "codex", panel: .codex, detectsFilePicker: true,
        transcriptStartsAfterFirstMessage: true
    )
    /// Antigravity:沒有可解析的面板;模型、effort、權限模式一律來自主機服務(ADR-0037)。
    static let antigravity = ScreenDialect(name: "antigravity")
    /// 其他種類:不讀面板、不顯示額外資訊(提示解析仍用通用規則)。
    public static let generic = ScreenDialect(name: "generic")
}

extension String {
    /// 去掉行尾空白(畫面解析共用)。
    func trimmingTrailingWhitespace() -> String {
        var result = self
        while let last = result.last, last == " " { result.removeLast() }
        return result
    }
}
