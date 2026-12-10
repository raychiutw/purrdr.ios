/// 頂列用量環的三種狀態(#644):一進聊天就是載入中(系統環形載入動畫),
/// 讀到資料換成百分比環,沒有資料或讀取失敗換成空環(#617)。三種的圓圈位置與大小一致。
enum UsageRingState: Equatable {
    case loading
    case value(UsageSummary)
    case empty

    /// - Parameters:
    ///   - summary: 目前拿得到的用量(讀完後才有結果)。
    ///   - isContextLoading: 這個聊天的 session 狀態還沒讀到第一次結果。
    ///   - isPlanLoading: 方案用量還有 Agent 在第一次載入。
    ///   - showsOpenProgress: 進入聊天準備超過約 0.4 秒(#940)。與用量讀取合併成同一個狀態(#1252):
    ///     頂列同一時間只有用量環那一格的一個轉圈(HIG Progress indicators),不額外多一個項目、寬度不變。
    static func make(
        summary: UsageSummary?, isContextLoading: Bool, isPlanLoading: Bool, showsOpenProgress: Bool = false
    ) -> UsageRingState {
        if showsOpenProgress { return .loading }
        // 第一次讀取還沒回來就先轉圈:對話紀錄算出的 context 只是退回值,不搶在讀取結果之前顯示。
        if isContextLoading || isPlanLoading { return .loading }
        return summary.map(UsageRingState.value) ?? .empty
    }

    var summary: UsageSummary? {
        if case .value(let summary) = self { summary } else { nil }
    }
}
