import PurrdrCore

/// 聊天畫面這段對話能用哪些入口(純值):對話來源的能力 × 唯讀裝置 × 主機支援。
/// 只看能力,不認來源名稱(purrdr.host#ADR-0042);herdr 的對話(沒有能力清單)維持原本行為;
/// 還不知道是哪一種就只有輸入列、也不送只限 herdr 的訊息。
/// 這裡只決定入口「能不能出現」,各入口自己的條件(例如工作中才有停止)照舊。
public enum ConversationOrigin: Equatable, Sendable {
    case herdr
    case source(ConversationSource)

    public init(_ agent: Agent) { self = agent.source.map(Self.source) ?? .herdr }
}

public struct ConversationFeatures: Equatable, Sendable {
    /// 是不是 herdr 的 Pane:畫面判讀、在場回報、status line、內建 slash 指令與整合狀態都只有 herdr 有。
    public var herdrPane: Bool
    /// 輸入列(唯讀裝置沒有)。
    public var composer: Bool
    /// 停止(唯讀裝置沒有)。
    public var stop: Bool
    public var terminal: Bool
    public var attachments: Bool
    /// `/` 與 `$` 選單。只有 herdr 的 Pane 另列內建指令(那是終端機的操作);貼到群組的文字不會執行 skill,沒有選單。
    public var skills: Bool
    /// `!` shell 模式。
    public var shellMode: Bool
    /// 用量環與用量面板。
    public var usage: Bool
    /// 模型、effort 與權限模式。其他來源要能直接送訊息給那個 Agent(群組發言不算);
    /// 主機支不支援另看 `agent_source_controls`。
    public var modelAndPermission: Bool
    /// 強制結束(送按鍵)。
    public var forceQuit: Bool
    /// 讀不讀、畫不畫主機上的 Send When Done 佇列(只看與整理,app 不排入;唯讀裝置由 model 不讀)。
    public var sendWhenDone: Bool
    public var gitChanges: Bool
    /// 能不能回答核准與提問(唯讀裝置不能)。
    public var answer: Bool
    /// 來源沒有回答能力:請使用者到那個工具回答(唯讀裝置也一樣看得到這句)。
    public var answerAtSource: Bool
    /// 聊天模式有東西可看或可做(能讀或能回答);沒有的終端機畫面不給切回聊天。
    public var chat = true
    /// 打開時直接是終端機:有終端機、讀不了對話的其他來源。
    public var opensInTerminal = false
    /// 是不是其他對話來源的聊天(不是 herdr 的 Pane)。
    public var isFromConversationSource = false
    /// 送出的文字會貼到群組,不是只給這個 Agent。
    public var postsToGroup = false

    public init(
        herdrPane: Bool, composer: Bool, stop: Bool, terminal: Bool, attachments: Bool, skills: Bool, shellMode: Bool, usage: Bool,
        modelAndPermission: Bool, forceQuit: Bool, sendWhenDone: Bool, gitChanges: Bool, answer: Bool, answerAtSource: Bool
    ) {
        self.answer = answer
        self.answerAtSource = answerAtSource
        self.forceQuit = forceQuit
        self.sendWhenDone = sendWhenDone
        self.gitChanges = gitChanges
        self.herdrPane = herdrPane
        self.composer = composer
        self.stop = stop
        self.terminal = terminal
        self.attachments = attachments
        self.skills = skills
        self.shellMode = shellMode
        self.usage = usage
        self.modelAndPermission = modelAndPermission
    }

    /// - Parameters:
    ///   - origin: 這段對話從哪裡來;還不知道是 `nil`。
    ///   - supportsAttachments: 這台主機與這個畫面能不能附加檔案(有沒有上傳能力)。
    ///   - hasSession: 這段對話有沒有真正的 session id(不是快取鍵)。
    public init(origin: ConversationOrigin?, isReadOnly: Bool = false, supportsAttachments: Bool = true, hasSession: Bool = false) {
        let herdr = origin == .herdr
        let capabilities: Set<ConversationCapability> = if case .source(let source)? = origin { source.capabilities } else { [] }
        // 還不知道從哪裡來:`herdr` 與能力都是空的。
        let stop = !isReadOnly && (herdr || capabilities.contains(.stop))
        // 佇列裡是「送出」的訊息,所以跟著能不能送判斷。
        let posts = capabilities.contains(.postToGroup)
        let sends = herdr || posts || capabilities.contains(.send)
        self.init(
            herdrPane: herdr,
            // 還不知道時仍放輸入列(可打草稿;要讀到 Agent 才能送)。
            composer: !isReadOnly && (origin == nil || sends),
            stop: stop,
            terminal: herdr || capabilities.contains(.terminal),
            attachments: herdr && supportsAttachments,
            skills: herdr || (capabilities.contains(.send) && !posts),
            shellMode: herdr,
            // 其他來源的聊天也看得到(帶 Pane 查那段對話的帳號);唯讀裝置一樣看得到。
            usage: origin != nil, modelAndPermission: herdr || (capabilities.contains(.send) && !posts),
            // 強制結束是送 ctrl+c 給 herdr 的 Pane;其他來源只有停止。
            forceQuit: herdr && stop,
            // 其他來源的佇列項目帶 session 供主機比對,沒有 session 的對話不會有佇列。
            sendWhenDone: herdr || (sends && hasSession),
            // 主機只接受 herdr 回報的工作資料夾。
            gitChanges: herdr,
            answer: !isReadOnly && (herdr || capabilities.contains(.answer)),
            // 能力清單會隨請求出現與收回:沒有 `answer` 時不管唯不唯讀都請使用者到那裡回答。
            answerAtSource: !herdr && origin != nil && !capabilities.contains(.answer))
        opensInTerminal = !herdr && capabilities.contains(.terminal) && !capabilities.contains(.read)
        chat = !opensInTerminal || capabilities.contains(.answer)
        postsToGroup = !isReadOnly && posts
        isFromConversationSource = !(herdr || origin == nil)
    }
}
