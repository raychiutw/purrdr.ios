import Foundation

/// Agent 設定檔的畫面組(ADR-0013、#441、#1413):哪些 Agent 有建議提示詞、等待畫面的說明不同
/// (畫面內容一律由主機判讀,app 不讀)。
///
/// 方言是常數表,以 `name` 為身分。
/// 模型、effort、權限模式的目前值與切換不在這裡:一律由主機服務回報與執行(`agent.controls`、`agent.controls.switch`,ADR-0037)。
public struct ScreenDialect: Sendable, Equatable {
    public let name: String
    /// 畫面灰色字的下一步建議(Claude Code)。
    public let readsPromptSuggestions: Bool
    /// 第一則訊息送出後才有對話紀錄(Codex):等待畫面的說明不同。
    public let transcriptStartsAfterFirstMessage: Bool

    package init(name: String, readsPromptSuggestions: Bool = false, transcriptStartsAfterFirstMessage: Bool = false) {
        self.name = name
        self.readsPromptSuggestions = readsPromptSuggestions
        self.transcriptStartsAfterFirstMessage = transcriptStartsAfterFirstMessage
    }
}

extension ScreenDialect {
    static let claude = ScreenDialect(name: "claude", readsPromptSuggestions: true)
    static let codex = ScreenDialect(name: "codex", transcriptStartsAfterFirstMessage: true)
    static let antigravity = ScreenDialect(name: "antigravity")
    /// 其他種類:不顯示額外資訊。
    public static let generic = ScreenDialect(name: "generic")
}
