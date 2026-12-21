import Foundation

/// 聊天列表的閱讀位置錨定(#923,#942 進入聊天落在最新底部時重用同一組規則)。純邏輯,不依賴 UIKit。
///
/// 規則:
/// 1. **只有對話列能當錨**(`ChatListRowPlan.isAnchorable`):頂端的「更早」列、工作中指示、提示與待送項目的高度與存在都會變,
///    拿來當錨會讓往上補讀完後畫面停在新內容的最頂端(使用者看到時間戳一路跳到最早的訊息)。
///    畫面上只看得到「更早」列(使用者停在最頂端)時,錨是畫面下方緊接著的第一個對話列:補讀後原本最舊的那則仍在畫面下方,舊訊息在它上面。
/// 2. **錨點只量一次**:往上補讀後列高分批量準、內容還會再套用幾次,每次套用都重新量「錨離頂端多遠」會把還沒補償完的位移當成原本的位置。
///    所以釘住的錨(`ChatListAnchorPin`)在 `pinDuration` 內、列還在、使用者沒有碰過列表時一律沿用最初量到的距離。
public struct ChatListScrollAnchor: Sendable, Equatable {
    public var rowID: String
    /// 錨的頂緣離可見頂端的距離(可為負:列跨過可見頂緣)。
    public var distanceFromVisibleTop: Double

    public init(rowID: String, distanceFromVisibleTop: Double) {
        self.rowID = rowID
        self.distanceFromVisibleTop = distanceFromVisibleTop
    }

    /// 由目前畫面上的列(加上緊接在畫面下方的幾列)量出錨:略過不能當錨的固定列,其餘照 `ChatListLayoutMath.readingAnchor`;
    /// 畫面上沒有對話列時退回畫面下方最近的對話列。
    public static func capture(rows: [ChatListLayoutMath.RowFrame], visibleTop: Double, visibleBottom: Double) -> ChatListScrollAnchor? {
        let anchorable = rows.filter { ChatListRowPlan.isAnchorable($0.id) }
        let row = ChatListLayoutMath.readingAnchor(in: anchorable, visibleTop: visibleTop, visibleBottom: visibleBottom)
            ?? anchorable.filter { $0.minY >= visibleBottom }.min { $0.minY < $1.minY }
        guard let row else { return nil }
        return ChatListScrollAnchor(rowID: row.id, distanceFromVisibleTop: row.minY - visibleTop)
    }

    /// 內容變動後,讓錨維持在原本距離時的 contentOffset.y。
    public func targetOffset(newRowMinY: Double, insetTop: Double) -> Double {
        ChatListLayoutMath.offsetKeepingRow(newRowMinY: newRowMinY, distanceFromVisibleTop: distanceFromVisibleTop, insetTop: insetTop)
    }
}

/// 釘住的錨:套用內容時決定用哪個錨,還原時取出要維持的錨。
public struct ChatListAnchorPin: Sendable, Equatable {
    /// 釘住後多久內視為「還在補償列高」;期間內的重新量測一律沿用原本的錨。
    public static let pinDuration: TimeInterval = 1

    public private(set) var anchor: ChatListScrollAnchor?
    private var pinnedAt: TimeInterval = 0
    /// 程式化捲動釋放了「已釘住的錨」的累計次數(測試用)。釋放後下一次內容套用會立刻重新釘住,
    /// 只看 `anchor` 會漏掉那個 nil 的瞬間,所以另外數事件。
    public private(set) var programmaticReleases = 0

    public init() {}

    /// 套用內容前呼叫:`candidate` 是此刻畫面量到的錨(跟隨最新時為 nil)。
    /// 回傳這次套用要維持的錨;沿用釘住的錨時 `candidate` 被忽略,`isPresent` 判斷釘住的列在新內容裡是否還在。
    /// `holdsPin` 為 true(往上補讀的頁還在讀)時釘住不受時間限制:讀頁可能超過 `pinDuration`,頁到之前畫面被夾回可捲範圍,
    /// 那時重新量的錨已經不是使用者原本的位置(#1097)。
    public mutating func resolve(
        candidate: ChatListScrollAnchor?, at now: TimeInterval, holdsPin: Bool = false, isPresent: (String) -> Bool
    ) -> ChatListScrollAnchor? {
        guard let candidate else {
            anchor = nil
            return nil
        }
        if let pinned = anchor, holdsPin || now - pinnedAt < Self.pinDuration, isPresent(pinned.rowID) {
            pinnedAt = now
            return pinned
        }
        anchor = candidate
        pinnedAt = now
        return candidate
    }

    /// 決策者要求維持 `rowID` 時,可還原的錨(列對不上、已超過釘住時間就沒有)。
    public func restorable(rowID: String, at now: TimeInterval, holdsPin: Bool = false) -> ChatListScrollAnchor? {
        guard let anchor, anchor.rowID == rowID, holdsPin || now - pinnedAt < Self.pinDuration else { return nil }
        return anchor
    }

    /// 程式化捲動(跳到最新、搜尋命中、捲到頂):捲動目標由決策者決定,釘住的舊錨不能再把畫面拉回原處。
    public mutating func releaseForProgrammaticScroll() {
        if anchor != nil { programmaticReleases += 1 }
        anchor = nil
    }

    /// 使用者碰了列表(開始拖曳):之後的位置由手指決定,不再還原。
    public mutating func release() {
        anchor = nil
    }
}
