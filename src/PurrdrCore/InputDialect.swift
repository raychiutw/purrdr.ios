import Foundation

/// Agent 設定檔的輸入組(ADR-0013、#440):送出 prompt 時的判斷(slash、`!` shell 模式、有沒有送出回條)。回答「需要你」不在這裡:題目與選項由主機判讀,答案走 `permission.answer`／`question.answer`(ADR-0037)。
///
/// 方言是常數表,以 `name` 為身分。
public struct InputDialect: Sendable, Equatable {
        public let name: String
    /// `/名稱` 開頭的文字會讓 Agent 開面板或執行本地指令:不等待、不補 Enter(R-P15、F6.5)。
    public let acceptsSlashCommands: Bool
    /// 草稿以 `!` 開頭是 Agent 的 shell 模式(F6.4):不等待、不補 Enter。
    public let acceptsShellCommands: Bool
    /// 送出後 herdr 看得到 Agent 開始工作的回條。Codex 沒有(共用 app server 下沒有輸入框狀態可看):只靠對話紀錄確認(R-P09)。
    public let givesDeliveryReceipt: Bool

    init(
        name: String, acceptsSlashCommands: Bool = false, acceptsShellCommands: Bool = false,
        givesDeliveryReceipt: Bool = true
    ) {
        self.name = name
        self.acceptsSlashCommands = acceptsSlashCommands
        self.acceptsShellCommands = acceptsShellCommands
        self.givesDeliveryReceipt = givesDeliveryReceipt
    }
}

extension InputDialect {
    static let claude = InputDialect(
        name: "claude", acceptsSlashCommands: true, acceptsShellCommands: true)
    static let codex = InputDialect(
        name: "codex", acceptsSlashCommands: true, givesDeliveryReceipt: false)
    /// `!` 開頭是 shell 模式(官方文件,只送文字、不送特殊按鍵;輸出在對話紀錄裡的呈現還沒錄過,所以不確認 shell 區塊)(#446)。
    static let antigravity = InputDialect(
        name: "antigravity", acceptsSlashCommands: true, acceptsShellCommands: true)
    /// 其他種類:不當 slash 送。
    static let generic = InputDialect(name: "generic")
}
