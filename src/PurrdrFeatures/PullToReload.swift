import SwiftUI

extension View {
    /// 往下拉重新載入。所有頁面都用這個,不直接用 `.refreshable`(`PullToReloadUsageTests` 守門)。
    ///
    /// 直接套在頁面的 `List`／`ScrollView`／`scrollableEmptyState()` 上,放在 sheet 與導覽目的地之前:
    /// 重新載入的動作會往內傳,套在外面會讓 sheet 裡的捲動區也能拉。
    /// 載入途中畫面換掉(例如列表變成空狀態)時照樣讀完:系統會取消 `.refreshable` 的 task,讀到一半被取消會被當成讀不到。
    func pullToReload(_ action: @escaping @MainActor () async -> Void) -> some View {
        refreshable { await Task { @MainActor in await action() }.value }
    }
}

/// `scrollableEmptyState()` 的容器:能重新載入的頁面,內容放得下也要拉得動。
struct ScrollableEmptyState: ViewModifier {
    @Environment(\.refresh) private var refresh

    func body(content: Content) -> some View {
        ScrollView { content.frame(maxWidth: .infinity) }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(refresh == nil ? .basedOnSize : .always)
    }
}
