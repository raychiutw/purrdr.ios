import Foundation

/// 從對話紀錄解析出的一則訊息(行為規格 §4.0 的共同訊息模型)。各 agent 的解析器都產生這個型別。
public struct TranscriptMessage: Sendable, Equatable, Codable, Identifiable {
    public enum Role: String, Sendable, Codable {
        case user
        case assistant
        case system
    }

    /// 穩定的 id:每次讀同一行都得到同一個值，去重才有效。
    public var id: String
    public var role: Role
    public var date: Date?
    public var isSidechain: Bool
    /// 依序的片段。
    public var parts: [TranscriptPart]
    /// 使用者訊息的上傳清單(主機排好;沒有上傳內容或舊版主機沒帶是 `nil`)。
    public var uploads: UploadList?

    public init(id: String, role: Role, date: Date?, isSidechain: Bool = false, parts: [TranscriptPart], uploads: UploadList? = nil) {
        self.uploads = uploads
        self.id = id
        self.role = role
        self.date = date
        self.isSidechain = isSidechain
        self.parts = parts
    }
}

/// 訊息中的一個片段。
public enum TranscriptPart: Sendable, Equatable, Codable {
    /// 文字(使用者打的字或 agent 的 markdown)。
    case text(String)
    case thinking(String)
    /// 工具呼叫。`displayName` 是主機排好的顯示名稱(MCP 工具「X Y」;舊版主機沒帶,顯示原名)。`input` 是扁平化的輸入預覽(最多 2,000 字);`path` 是編輯／讀取類工具的檔案路徑。
    case toolCall(id: String?, name: String, input: String, path: String?, displayName: String? = nil)
    /// 工具結果(最多 4,000 字)。`source` 只有摘錄被截斷時才有(主機的不透明來源位置,#901):
    /// 帶回 `conversation.tool_output` 分頁讀全文,app 不解析。`question` 只有提問(AskUserQuestion)的結果才有,
    /// 由主機解析好(舊版主機沒有):app 不從結果文字判讀。`delegation` 同理,只有委派工具(Agent／Task／Workflow、SendMessage)的結果才有。
    case toolResult(callID: String?, text: String, isError: Bool, source: String? = nil, question: QuestionResult? = nil,
                    delegation: DelegationResult? = nil)
    /// 載入了 skill(`Skill` 工具，或 slash 指令載入的 skill)。
    case skill(name: String)
    /// 系統註記(例如本地 slash 指令的輸出)。
    case note(String)
    /// 使用者中斷了 Agent(#811):畫面顯示在地化的系統註記，不是使用者泡泡。
    case interruption(InterruptionKind)
    /// 使用者附的圖片張數。
    case images(Int)
    /// `Agent`／`Task`／`Workflow` 工具呼叫(F10):成為 subagent 或 workflow 卡。
    case delegation(DelegationCall)
    /// Harness 寫的背景任務通知(§4.6)。只更新卡片，不自成一列。
    case taskNotification(TaskNotification)
    /// Subagent 的 hand-back 報告(§4.6,2.1.294 起)。只更新卡片，不自成一列。
    case handBack(from: String, report: String)
    /// 使用者打的 `!` 指令(`<bash-input>`,已修剪)。
    case shellInput(String)
    /// 上一個 `!` 指令的輸出(`<bash-stdout>`、`<bash-stderr>`)。
    case shellOutput(ShellOutput)
    /// Agent 寫入或修改的主機檔案(#224):成為檔案卡片。
    case agentFile(AgentFileReference)
    /// Agent 之間互相寄的訊息(主機給的片段,#1727):成為左側灰底卡片,不是使用者的話。
    case agentMessages(AgentMessages)
    /// 整則回覆只是「沒有要回報的事」(主機給的片段,#1727)。
    case quiet
}

/// 一則 `agentMessages` 片段。
public struct AgentMessages: Sendable, Equatable, Codable {
    public enum Direction: String, Sendable, Equatable, Codable {
        /// 別的 Agent 寄給這段對話。
        case received
        /// 這段對話寄出(交給別的 Agent)。
        case sent
    }

    public var direction: Direction
    public var items: [AgentMail]

    public init(direction: Direction, items: [AgentMail]) {
        self.direction = direction
        self.items = items
    }
}

/// 一封訊息:寄件者(寄出時是收件者)、主旨、內文。名稱與主旨可能沒有。
public struct AgentMail: Sendable, Equatable, Codable {
    public var name: String?
    public var subject: String?
    public var body: String

    public init(name: String?, subject: String?, body: String) {
        self.name = name
        self.subject = subject
        self.body = body
    }
}

/// 中斷的種類。
public enum InterruptionKind: String, Sendable, Equatable, Codable {
    /// 使用者停止了 Agent 的回應。
    case stopped
    /// 使用者中斷，正要執行的工具沒有執行。
    case toolNotRun
}

/// Shell `!` 指令的輸出(行為規格 F5.9):已解 HTML 跳脫、去掉 ANSI 色碼與前後換行，各自最多 20,000 字。
public struct ShellOutput: Sendable, Equatable, Codable {
    public var stdout: String
    public var stderr: String
    /// 有任一邊超過上限被截斷。
    public var isTruncated: Bool

    public init(stdout: String, stderr: String, isTruncated: Bool = false) {
        self.stdout = stdout
        self.stderr = stderr
        self.isTruncated = isTruncated
    }
}
