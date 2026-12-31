import Observation
import PurrdrAgentFeatures

/// 聊天 tab 的徽章數字(#581):根畫面只讀這個數字,不直接讀合併列表,所以列表上別的變化(預覽、狀態)不會讓根畫面重算;
/// 「需要你」的數量真的變了才通知。
@MainActor
@Observable
package final class NeedsYouBadge {
    package private(set) var count: Int
    /// Bot 分頁的數字(#1739)。
    package private(set) var botCount: Int
    @ObservationIgnored private let merged: MergedAgentListModel
    @ObservationIgnored private var isTracking = false

    package init(merged: MergedAgentListModel) {
        self.merged = merged
        count = merged.needsYouCount(in: .chats)
        botCount = merged.needsYouCount(in: .bots)
    }

    /// 開始跟著列表更新數字(只啟動一次)。
    package func start() {
        guard !isTracking else { return }
        isTracking = true
        track()
    }

    private func track() {
        let latest = withObservationTracking {
            (merged.needsYouCount(in: .chats), merged.needsYouCount(in: .bots))
        } onChange: { [weak self] in
            // onChange 在變更前呼叫:讓出一次再讀新值並重新追蹤。
            Task { @MainActor in self?.track() }
        }
        if latest.0 != count { count = latest.0 }
        if latest.1 != botCount { botCount = latest.1 }
    }
}
