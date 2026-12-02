import Foundation

/// 一次讀到的方案用量(#176):各用量週期已用的比例與重置時間。
public struct PlanUsage: Equatable, Sendable {
    public struct Period: Equatable, Sendable {
        public enum Kind: Equatable, Hashable, Sendable { case fiveHour, week }

        public var kind: Kind
        /// 這份用量屬於哪個模型群組(同一個用量週期可以依群組有多份,Antigravity,#448);Claude、Codex 只有 `.general`。
        public var group: Group
        /// 已用比例，0～100(來源可能超出，顯示時夾住)。
        public var usedPercentage: Double
        public var resetsAt: Date?

        public init(kind: Kind, group: Group = .general, usedPercentage: Double, resetsAt: Date?) {
            self.kind = kind
            self.group = group
            self.usedPercentage = usedPercentage
            self.resetsAt = resetsAt
        }

        /// 一天的長度;短於一天的用量週期算 5 小時。
        public static let day: TimeInterval = 24 * 60 * 60

        /// 比例夾在 0～100。
        public static func clamped(_ percentage: Double) -> Double { min(max(percentage, 0), 100) }

        /// 重置時間已過:這個週期的值是舊的,畫面標「已重置」,不當成現在的用量。沒有重置時間的不算。
        public func hasReset(at now: Date) -> Bool { resetsAt.map { $0 <= now } ?? false }
    }

    /// 查詢時登入的帳號(只給裝置比對同一個帳號,不寫入記錄、不送後台)。
    public struct Account: Equatable, Sendable {
        public var email: String?
        public var workspace: String?

        public init(email: String?, workspace: String?) {
            self.email = email
            self.workspace = workspace
        }

        /// 同一個帳號才合併:email(不分大小寫)與工作區都相同;沒有 email 認不出來,不合併。
        public func isSameAccount(as other: Account) -> Bool {
            guard let email, let otherEmail = other.email, !email.isEmpty else { return false }
            return email.lowercased() == otherEmail.lowercased() && workspace == other.workspace
        }
    }

    /// 用量依哪個維度分群組:一般(整個方案共用)、Antigravity 的 Gemini 模型與第三方模型。
    public enum Group: Equatable, Hashable, Sendable {
        case general, gemini, thirdParty

        /// 模型名稱所屬的群組(Gemini 開頭是 Gemini,其他是第三方);沒有名稱是 `nil`。
        public init?(modelName: String) {
            let name = modelName.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            self = name.lowercased().hasPrefix("gemini") ? .gemini : .thirdParty
        }
    }

    public var periods: [Period]
    /// 來源擷取這份用量的時間。
    public var capturedAt: Date
    /// 來源回報的目前模型所屬群組(Antigravity 的 statusline 有目前模型);沒有時是 `nil`。
    public var activeGroup: Group?
    /// 這次查詢失敗,顯示的是同一帳號上次成功的值與時間。
    public var isStale: Bool
    /// 查詢時登入的帳號;來源沒有回報時是 `nil`。
    public var account: Account?

    public init(periods: [Period], capturedAt: Date, activeGroup: Group? = nil, isStale: Bool = false, account: Account? = nil) {
        self.periods = periods
        self.capturedAt = capturedAt
        self.activeGroup = activeGroup
        self.isStale = isStale
        self.account = account
    }
}

extension PlanUsage {
    /// Claude 的 `usage.claude` 結果;沒有任何週期是沒有資料(`nil`)。
    public init?(claudeResult result: HostServiceProtocol.UsageClaudeResult, now: Date) {
        self.init(
            hostServicePeriods: result.periods, capturedAt: result.capturedAt, now: now, isStale: result.stale == true,
            email: result.accountEmail, workspace: result.accountWorkspace)
    }

    /// Codex 的 `usage.codex` 結果;沒有任何週期是沒有資料(`nil`)。
    public init?(codexResult result: HostServiceProtocol.UsageCodexResult, now: Date) {
        self.init(
            hostServicePeriods: result.periods, capturedAt: result.capturedAt, now: now, isStale: result.stale == true,
            email: result.accountEmail, workspace: result.accountWorkspace)
    }

    /// Antigravity 的 `usage.antigravity` 結果;沒有任何週期是沒有資料(`nil`)。不認得的群組或週期種類略過。
    public init?(antigravityResult result: HostServiceProtocol.UsageAntigravityResult, now: Date) {
        let periods: [Period] = result.periods.compactMap { period in
            guard let kind = period.kind.planUsageKind else { return nil }
            let group: Group
            switch period.group {
            case .gemini: group = .gemini
            case .thirdParty: group = .thirdParty
            case .unrecognized: return nil
            }
            return Period(kind: kind, group: group, usedPercentage: period.usedPercentage, resetsAt: period.resetsAt.flatMap(Self.date(from:)))
        }
        guard !periods.isEmpty else { return nil }
        self.init(
            periods: periods, capturedAt: result.capturedAt.flatMap(Self.date(from:)) ?? now,
            activeGroup: result.model.flatMap(Group.init(modelName:)))
    }

    private init?(
        hostServicePeriods periods: [HostServiceProtocol.PlanUsagePeriod], capturedAt: String?, now: Date, isStale: Bool,
        email: String?, workspace: String?
    ) {
        let known: [Period] = periods.compactMap { period in
            period.kind.planUsageKind.map {
                Period(kind: $0, usedPercentage: period.usedPercentage, resetsAt: period.resetsAt.flatMap(Self.date(from:)))
            }
        }
        guard !known.isEmpty else { return nil }
        self.init(
            periods: known, capturedAt: capturedAt.flatMap(Self.date(from:)) ?? now, isStale: isStale,
            account: (email != nil || workspace != nil) ? Account(email: email, workspace: workspace) : nil)
    }

    private static func date(from text: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text))
    }
}

extension HostServiceProtocol.PlanUsagePeriodKind {
    /// 不認得的種類(較新版本才有)是 `nil`,不當成別的週期。
    fileprivate var planUsageKind: PlanUsage.Period.Kind? {
        switch self {
        case .fiveHour: .fiveHour
        case .week: .week
        case .unrecognized: nil
        }
    }
}

/// 查一次方案用量的成本。兩者都不花的來源才可以在畫面開著時定期重整。
public struct PlanUsageQueryCost: Equatable, Sendable {
    public var spendsTokens: Bool
    public var needsTransfer: Bool

    public init(spendsTokens: Bool, needsTransfer: Bool) {
        self.spendsTokens = spendsTokens
        self.needsTransfer = needsTransfer
    }

    public var refreshesAutomatically: Bool { !spendsTokens && !needsTransfer }

    /// 不花 token 也不需要傳輸(Demo 主機的本機假資料)。
    public static let free = PlanUsageQueryCost(spendsTokens: false, needsTransfer: false)
    /// 經主機通道讀取：不花 token,但需要傳輸。
    public static let transfer = PlanUsageQueryCost(spendsTokens: false, needsTransfer: true)
}

extension ClaudeUsage {
    /// 換成方案用量(5 小時在前、每週在後;沒有的用量週期不列)。
    public var planUsage: PlanUsage {
        let periods: [PlanUsage.Period] = [(PlanUsage.Period.Kind.fiveHour, fiveHour), (.week, week)].compactMap { kind, value in
            value.map { PlanUsage.Period(kind: kind, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt) }
        }
        return PlanUsage(periods: periods, capturedAt: capturedAt)
    }
}
