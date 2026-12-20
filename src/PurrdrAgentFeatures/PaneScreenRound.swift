import Foundation
import PurrdrCore

/// 每輪的 Pane 畫面判讀(#559、#1413):聊天輪詢裡所有要看 Pane 畫面的用途都向這裡要主機判讀的結果(`pane.screen_state`,ADR-0037);
/// app 不讀畫面文字(面板、「需要你」、控制切換都由主機判讀或執行)。**同一輪最多一次 `pane.screen_state`**。
/// 指令預算(R-F01、#204)寫在這個 interface:用途只說「我要看畫面」,讀不讀、讀哪種格式由這裡決定,
/// 新增一種用途不會不小心多送一個主機指令。
///
/// - 一輪從 `begin()` 起算(聊天的 `poll()` 開頭);輪詢迴圈裡 `poll()` 之後的狀態列、權限模式探測屬於同一輪。
/// - 即時預覽、建議提示詞、背景 agents 窗格與狀態列不在這裡:它們由主機判讀(`pane.screen_state`,ADR-0037,#1409)。
@MainActor
package final class PaneScreenRound {
    /// 向主機問畫面判讀(`pane.screen_state`);不問(主機沒宣告能力)或失敗回 `nil`。
    package var readState: @MainActor ([ScreenStateItem]) async -> ReportedScreenState?
    /// 這一輪宣告要的項目(依序、不重複)。
    private var declared: [ScreenStateItem] = []
    /// 這一輪送出去的項目;`nil` = 這一輪還沒送過 `pane.screen_state`。
    private var requestedItems: [ScreenStateItem]?
    private var state: ReportedScreenState?
    /// 這一輪已送出的 `pane.screen_state` 數(給測試與診斷;結構上最多 1)。
    package private(set) var stateReadCount = 0

    package init(readState: @escaping @MainActor ([ScreenStateItem]) async -> ReportedScreenState? = { _ in nil }) {
        self.readState = readState
    }

    /// 宣告這一輪會要哪些畫面判讀項目(`begin()` 之後、第一次 `screenState(for:)` 之前)。
    /// 一輪最多一次 `pane.screen_state`,把宣告的項目合成一次請求:結構上保證,呼叫點不必條件互斥。
    package func declare(_ items: [ScreenStateItem]) {
        for item in items where !declared.contains(item) { declared.append(item) }
    }

    /// 這一輪主機判讀的某一項:第一次要時送出合併後的請求(宣告的項目加這一項),之後共用結果;
    /// 這一輪已送過、卻沒包含這一項(沒宣告)時是 `nil`,留到下一輪。
    package func screenState(for item: ScreenStateItem) async -> ReportedScreenState? {
        if requestedItems == nil {
            let items = declared.contains(item) ? declared : declared + [item]
            requestedItems = items
            stateReadCount += 1
            state = await readState(items)
        }
        guard requestedItems?.contains(item) == true else { return nil }
        return state
    }

    /// 開始新的一輪:丟掉上一輪讀到的畫面。
    package func begin() {
        declared = []
        requestedItems = nil
        state = nil
        stateReadCount = 0
    }
}
