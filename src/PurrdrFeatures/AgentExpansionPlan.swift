import PurrdrCore

/// Agent 頁每種 Agent 底下直接列出的項目(#1265、#1484、ADR-0020 補遺):純值,不碰主機,`swift test` 可驗證。
/// 沒有組別小標題、沒有「進階」,項目依序直接列出。
struct AgentExpansionPlan: Equatable {
    enum Item: Hashable { case integration, claudeHook, antigravityHook, antigravityUsage, codexTitle }

    var items: [Item] = []
    /// 這支裝置只能看:會寫主機的項目停用,並說明。
    var readOnlyNote = false
    /// Agent 沒啟用:不顯示設定項目。
    var needsEnable = false
    /// 用量讀取的開關是否停用(唯讀)。
    var usageIsDisabled = false

    /// Agent 開著且有內容才直接顯示設定(#1417:沒有展開標題;關著不顯示)。
    var showsInline: Bool { !needsEnable && !isEmpty }

    /// 沒有任何內容(列上的狀態已說完):不顯示。
    var isEmpty: Bool { items.isEmpty && !readOnlyNote }

    /// 偵測結果只在 Agent 名稱那一列的副標題說(#1417),不在設定裡重複。
    static func make(agent: AgentID, isEnabled: Bool, showsIntegration: Bool, isReadOnly: Bool) -> AgentExpansionPlan {
        var plan = AgentExpansionPlan()
        // 沒啟用:不顯示會寫主機的設定項目。
        guard isEnabled else {
            plan.needsEnable = true
            return plan
        }
        if showsIntegration { plan.items.append(.integration) }
        switch agent {
        case .claude:
            plan.items.append(.claudeHook)
        case .agy:
            plan.items += [.antigravityHook, .antigravityUsage]
            plan.usageIsDisabled = isReadOnly
        case .codex:
            plan.items.append(.codexTitle)
        default:
            break
        }
        // 有會寫主機的項目(手機核准、用量開關、標題設定)才說明唯讀;整合列自己會說明。
        plan.readOnlyNote = isReadOnly && plan.items.contains { $0 != .integration }
        return plan
    }
}
