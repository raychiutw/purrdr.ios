import PurrdrCore

/// 聊天畫面這段對話能用哪些入口(純值):對話來源的能力 × 唯讀裝置 × 主機支援。
/// 只看能力,不認來源名稱(purrdr.host#ADR-0042);herdr 的對話(沒有能力清單)維持原本行為。
/// 這裡只決定入口「能不能出現」,各入口自己的條件(例如工作中才有停止)照舊。
public struct ConversationFeatures: Equatable, Sendable {
    /// 是不是 herdr 的 Pane:畫面判讀、`agent.controls`、在場回報、status line、slash 清單與整合狀態都只有 herdr 有。
    public var herdrPane: Bool
    /// 輸入列(唯讀裝置沒有)。
    public var composer: Bool
    /// 停止(唯讀裝置沒有)。
    public var stop: Bool
    public var terminal: Bool
    public var attachments: Bool
    /// slash 指令與 `!` shell 模式。
    public var slash: Bool
    /// 用量環與用量面板。
    public var usage: Bool
    /// 模型、effort 與權限模式。
    public var modelAndPermission: Bool

    public init(
        herdrPane: Bool, composer: Bool, stop: Bool, terminal: Bool, attachments: Bool, slash: Bool, usage: Bool,
        modelAndPermission: Bool
    ) {
        self.herdrPane = herdrPane
        self.composer = composer
        self.stop = stop
        self.terminal = terminal
        self.attachments = attachments
        self.slash = slash
        self.usage = usage
        self.modelAndPermission = modelAndPermission
    }

    /// - Parameters:
    ///   - source: 其他對話來源;herdr 的對話是 `nil`。
    ///   - supportsAttachments: 這台主機與這個畫面能不能附加檔案(有沒有上傳能力)。
    public init(source: ConversationSource?, isReadOnly: Bool = false, supportsAttachments: Bool = true) {
        let herdr = source == nil
        let capabilities = source?.capabilities ?? []
        self.init(
            herdrPane: herdr,
            composer: !isReadOnly && (herdr || capabilities.contains(.send)),
            stop: !isReadOnly && (herdr || capabilities.contains(.stop)),
            terminal: herdr || capabilities.contains(.terminal),
            attachments: herdr && supportsAttachments,
            slash: herdr, usage: herdr, modelAndPermission: herdr)
    }
}
