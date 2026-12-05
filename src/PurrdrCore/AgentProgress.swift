import Foundation

/// 一個 Agent 的進度(#307):context 用量百分比與待辦清單，由主機服務從對話紀錄算出(ADR-0024)。
public struct AgentProgress: Sendable, Equatable {
    public enum TodoStatus: Sendable, Equatable { case pending, inProgress, completed }

    public struct Todo: Sendable, Equatable {
        public var text: String
        public var status: TodoStatus
        public init(text: String, status: TodoStatus) {
            self.text = text
            self.status = status
        }
    }

    public enum ContextLevel: Sendable, Equatable { case normal, warning, critical }

    public var contextPercent: Int?
    public var todos: [Todo]

    public init(contextPercent: Int? = nil, todos: [Todo] = []) {
        self.contextPercent = contextPercent
        self.todos = todos
    }

    /// 主機給的進度(ADR-0024):context 用主機口徑的已用與上限,上限沒有就不猜百分比;待辦狀態同對話紀錄的寫法。
    public init(host: HostServiceProtocol.ConversationProgress) {
        todos = (host.todos ?? []).compactMap { Self.todo(text: $0.text, status: $0.status) }
        guard let context = host.context else { return }
        tokens = context.tokens
        window = context.limit
        contextPercent = context.limit.flatMap { $0 > 0 ? min(100, max(0, Int((Double(context.tokens) * 100 / Double($0)).rounded()))) : nil }
    }

    /// 主機給的 token 數、模型與上限(推算百分比用，不參與比較以外的用途)。
    private var tokens: Int?
    private var model: String?
    private var window: Int?
    /// 主機給的 context token 數(沒給是 `nil`)。
    public var contextTokens: Int? { tokens }

    /// context 視窗上限(token 數):紀錄帶的上限優先,否則查模型目錄(`ContextWindowCatalog`);查不到或分不出來是 `nil`(不猜)。
    public var contextLimit: Int? {
        guard tokens != nil || window != nil else { return nil }
        return window ?? ContextWindowCatalog.limit(forModel: model, tokens: tokens ?? 0)
    }

    public var todoDone: Int { todos.filter { $0.status == .completed }.count }
    public var todoTotal: Int { todos.count }

    /// 70% 起橙、85% 起紅(原型 #t307-d)。
    public var contextLevel: ContextLevel {
        guard let contextPercent else { return .normal }
        return contextPercent >= 85 ? .critical : contextPercent >= 70 ? .warning : .normal
    }

    public var isEmpty: Bool { contextPercent == nil && todos.isEmpty }

    /// 以較新的讀取為主，缺的欄位沿用 `older`(列表預覽每次只讀檔尾或附加的部分)。
    public func merging(over older: AgentProgress) -> AgentProgress {
        var merged = self
        if merged.contextPercent == nil { merged.contextPercent = older.contextPercent }
        if merged.todos.isEmpty { merged.todos = older.todos }
        return merged
    }

    private static func todo(text: String?, status: String?) -> Todo? {
        guard let text, !text.isEmpty else { return nil }
        let value: TodoStatus = switch status {
        case "completed": .completed
        case "in_progress": .inProgress
        default: .pending
        }
        return Todo(text: text, status: value)
    }
}
