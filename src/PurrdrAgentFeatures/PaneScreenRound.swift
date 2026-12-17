import Foundation
import PurrdrCore

/// 每輪的 Pane 畫面(#559):聊天輪詢裡所有要看 Pane 畫面的用途(提示、slash 面板、
/// 背景 agents 窗格、權限模式切換確認)都向這裡要;**同一輪最多讀一次**,後來的需求共用已讀到的畫面。
/// 指令預算(R-F01、#204)寫在這個 interface:用途只說「我要看畫面」,讀不讀、讀哪種格式由這裡決定,
/// 新增一種用途不會不小心多送一個主機指令。
///
/// - 一輪從 `begin()` 起算(聊天的 `poll()` 開頭);輪詢迴圈裡 `poll()` 之後的狀態列、權限模式探測屬於同一輪。
/// - 格式一律是純文字。即時預覽與建議提示詞不在這裡:它們由主機判讀(`pane.screen_state`,ADR-0037,#1409)。
/// - 讀不到(主機離線、服務太舊…)**不快取**:同一輪下一個需求會再試一次,與原本各用途自己讀時的行為相同。
/// - 唯一的例外是 `.permissionModeVerify`:按了 Shift+Tab 之後要確認畫面真的變了,每次都重讀(讀到的畫面
///   也算這輪已讀)。
/// - 主機服務太舊讀不了畫面時,說明放在 `updateRequiredMessage`(讀得到就拿掉)。
@MainActor
package final class PaneScreenRound {
    /// 這次要用畫面做什麼。
    package enum Need: Equatable, Sendable, CaseIterable {
        /// 找「需要你」的提示。
        case prompt
        /// 找 slash 面板。
        case panel
        /// 背景 agents 窗格。
        case agentsPane
        /// 按 Shift+Tab 之後確認權限模式:一律重讀。
        case permissionModeVerify

        fileprivate var alwaysReads: Bool { self == .permissionModeVerify }
    }

    private let readPane: @MainActor (PaneReadFormat) async throws -> String

    private var plain: String?
    /// 這一輪已知 pane 不存在(`pane_not_found`):不再為其他需求重讀。
    private var paneIsGone = false
    /// 這一輪已經送出的 `pane.read` 數(給測試與診斷)。
    package private(set) var readCount = 0
    /// 主機服務太舊讀不了畫面時的說明;讀得到、或是其他原因失敗時為 `nil`。
    package private(set) var updateRequiredMessage: String?

    /// 向主機問畫面判讀(`pane.screen_state`);不問(主機沒宣告能力)或失敗回 `nil`。
    package var readState: @MainActor ([ScreenStateItem]) async -> ReportedScreenState?
    /// 這一輪宣告要的項目(依序、不重複)。
    private var declared: [ScreenStateItem] = []
    /// 這一輪送出去的項目;`nil` = 這一輪還沒送過 `pane.screen_state`。
    private var requestedItems: [ScreenStateItem]?
    private var state: ReportedScreenState?
    /// 這一輪已送出的 `pane.screen_state` 數(給測試與診斷;結構上最多 1)。
    package private(set) var stateReadCount = 0

    package init(
        read: @escaping @MainActor (PaneReadFormat) async throws -> String,
        readState: @escaping @MainActor ([ScreenStateItem]) async -> ReportedScreenState? = { _ in nil }
    ) {
        readPane = read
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

    /// 這一輪已經有畫面可共用。
    package var hasScreen: Bool { plain != nil }

    /// 開始新的一輪:丟掉上一輪讀到的畫面。
    package func begin() {
        plain = nil
        paneIsGone = false
        readCount = 0
        declared = []
        requestedItems = nil
        state = nil
        stateReadCount = 0
    }

    /// 這個需求要的畫面(純文字);讀不到是 `nil`。暫時讀不到不快取(下一個需求再試),pane 不存在則這一輪不再讀。
    package func screen(for need: Need) async -> String? {
        if !need.alwaysReads, plain != nil { return plain }
        if paneIsGone { return nil }
        do {
            let screen = try await readPane(.text)
            readCount += 1
            updateRequiredMessage = nil
            plain = screen
            return screen
        } catch let error as HostServiceError {
            if case .hostServiceUpdateRequired = error { updateRequiredMessage = HostErrorText.hostServiceMessage(error) }
            return nil
        } catch HerdrError.herdr(let code, _) where code == "pane_not_found" {
            paneIsGone = true
            return nil
        } catch {
            return nil
        }
    }
}
