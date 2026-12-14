import PurrdrCore

/// Agent 頁每種 Agent 就地展開的編排規則(#1265、ADR-0020 補遺):純值,不碰主機,`swift test` 可驗證。
/// 展開依序是「常用」「用量讀取」「進階」;進階是空的就不顯示。
struct AgentExpansionPlan: Equatable {
    enum Group: Hashable { case common, usageReading, advanced }
    enum Item: Hashable { case detection, integration, claudeHook, antigravityHook, codexTitle, codexLauncher }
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

    /// 啟用開關動作後的展開狀態(#1353):打開就展開、關閉就收合;開關動作優先於上一次手動的展開狀態。
    static func expandedAfterToggle(isEnabled: Bool) -> Bool { isEnabled }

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

    /// `detectionMissing`:偵測結果是「沒找到」才在常用列出(列上的狀態已說「在主機上找到」,不重複)。
    static func make(
        agent: AgentID, isEnabled: Bool, detectionMissing: Bool = false, showsIntegration: Bool, isReadOnly: Bool
    ) -> AgentExpansionPlan {
        var plan = AgentExpansionPlan()
        if detectionMissing { plan.common = [.detection] }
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
