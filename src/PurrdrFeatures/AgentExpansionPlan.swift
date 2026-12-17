import PurrdrCore

/// Agent 設定的編排規則(#1265、ADR-0020 補遺):純值,不碰主機,`swift test` 可驗證。
/// 設定依序是「常用」「用量讀取」「進階」;進階是空的就不顯示。
struct AgentExpansionPlan: Equatable {
    enum Group: Hashable { case common, usageReading, advanced }
    enum Item: Hashable { case integration, claudeHook, antigravityHook, codexTitle, codexLauncher }
    enum UsageReading: Equatable {
        /// 這種 Agent 沒有方案用量。
        case none
        /// 讀用量不需要改主機設定(Claude、Codex 走 API),沒有開關。
        case alwaysOn
        /// 要先同意改主機設定,有開關(Antigravity)。
        case toggle
    }

    var common: [Item] = []
    var usageReading: UsageReading = .none
    var advanced: [Item] = []
    /// 這支裝置只能看:展開裡會寫主機的項目停用,並說明。
    var readOnlyNote = false
    /// Agent 沒啟用:只顯示偵測結果與「先開啟」的說明。
    var needsEnable = false
    /// 用量讀取的開關是否停用(唯讀)。
    var usageIsDisabled = false

    /// Agent 開著且有內容才直接顯示設定(#1417:沒有展開標題;關著不顯示)。
    var showsInline: Bool { !needsEnable && !isEmpty }

    /// 展開內由上到下的組別。
    var groups: [Group] {
        var result: [Group] = []
        if !common.isEmpty || needsEnable { result.append(.common) }
        if usageReading != .none { result.append(.usageReading) }
        if !advanced.isEmpty { result.append(.advanced) }
        return result
    }

    /// 展開裡沒有任何內容(列上的狀態已說完):整個展開列不顯示。
    var isEmpty: Bool { groups.isEmpty && !readOnlyNote }

    /// 偵測結果只在 Agent 名稱那一列的副標題說(#1417),不在設定裡重複。
    static func make(agent: AgentID, isEnabled: Bool, showsIntegration: Bool, isReadOnly: Bool) -> AgentExpansionPlan {
        var plan = AgentExpansionPlan()
        // 沒啟用:不顯示會寫主機的設定項目,先請使用者開啟。
        guard isEnabled else {
            plan.needsEnable = true
            return plan
        }
        if showsIntegration { plan.common.append(.integration) }
        switch agent {
        case .claude:
            plan.common.append(.claudeHook)
            plan.usageReading = .alwaysOn
        case .agy:
            plan.common.append(.antigravityHook)
            plan.usageReading = .toggle
            plan.usageIsDisabled = isReadOnly
        case .codex:
            plan.usageReading = .alwaysOn
            plan.advanced = [.codexTitle, .codexLauncher]
        default:
            break
        }
        // 有會寫主機的項目(手機核准、用量開關、進階)才說明唯讀;整合列自己會說明。
        let writes = plan.common.contains { $0 == .claudeHook || $0 == .antigravityHook }
            || plan.usageReading == .toggle || !plan.advanced.isEmpty
        plan.readOnlyNote = isReadOnly && writes
        return plan
    }
}
