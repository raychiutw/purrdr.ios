import Foundation

/// 聊天列表的定位(ADR-0014、#1281):**意圖與量測分開**的深模組。
///
/// 使用者想看哪裡只有三種意圖,而且**只有使用者的手勢與明確動作(跳到最新、搜尋命中、送出)能改變它**;
/// 內容套用、列高改變、鍵盤、inset、字級、排版造成的位移都只是「世界變了」,不碰意圖。
/// - `opening`:剛打開,還沒定位過。視同貼最新,量到「已經在最底」才算開完。快取先顯示、主機內容後接上、列高重新量準,都還在開啟中。
/// - `pinnedToLatest`:貼著最新(底部錨定)。
/// - `reading`:使用者在讀舊的內容(錨是畫面上第一列),新內容不能把畫面拉走。
///
/// 輸出是**一個目標**(`nextTarget`):UIKit 在每次排版完詢問,有目標就執行,直到回 `nil`(收斂由這裡判定,
/// 不靠執行端的重試額度或次數)。純邏輯,不依賴 SwiftUI／UIKit,也不讀時鐘。
public struct ChatPositioning: Sendable, Equatable {
    public enum Intent: Sendable, Equatable {
        case opening
        case pinnedToLatest
        case reading(anchorRowID: String?)

        /// 診斷用的類別名稱(不含內容)。
        public var kind: String {
            switch self {
            case .opening: "opening"
            case .pinnedToLatest: "pinnedToLatest"
            case .reading: "reading"
            }
        }
    }

    /// 新內容的來源(影響閱讀中怎麼維持位置)。
    public enum ContentCause: Sendable, Equatable {
        case userSent, olderLoaded, agentReply, refreshed
    }

    public enum Event: Sendable, Equatable {
        /// 時間軸有變更(內容還沒套用到列表)。
        case timeline(ConversationTimeline.Update)
        /// 新內容已套用到列表;`anchorRowID` 是閱讀中時套用前畫面上第一列。`hasContent` 是列表現在有沒有列。
        case contentApplied(anchorRowID: String?, hasContent: Bool)
        case userBeganDragging
        /// 手指放開(慣性結束時也送一次)。
        case userEndedDragging(distanceFromBottom: Double)
        /// 使用者造成的捲動位移;**只有這類事件能由量測改變意圖**。
        case userScrolled(distanceFromBottom: Double)
        /// 排版或程式造成的位移與內容尺寸變動:只更新量測,不改意圖。
        case measured(distanceFromBottom: Double)
        /// 鍵盤、輸入列、列表高度改變(貼最新時要再對準底部)。
        case viewportChanged
        case keyboardAnimation(isRunning: Bool)
        case menu(isOpen: Bool)
        /// 釘住的閱讀錨過期或不在了:不再維持位置。
        case anchorExpired
        /// 程式動畫捲動開始或結束(動畫途中不再下指令)。
        case scrollAnimation(isRunning: Bool)
        /// 畫面上第一個可見列(往上補舊訊息、重新整理時要維持的位置)。
        case firstVisibleRowChanged(id: String?)
        /// 「跳到最新」按鈕。
        case jumpToLatest
        /// 搜尋命中:捲到那一列並進入閱讀。
        case revealRow(id: String)
        /// 上方 inset 改了(玻璃導覽列、橫幅);原本貼著頂端的要維持貼著。
        case topInsetChanged(wasAtTopEdge: Bool)
    }

    /// 一刻的目標。
    public enum Target: Sendable, Equatable {
        /// 底緣對齊最底(貼最新、開啟)。`animated` 只有「跳到最新」那一次為 true。
        case bottom(animated: Bool)
        /// 把那一列捲進畫面(底緣停在可見底緣;搜尋命中)。
        case row(id: String, animated: Bool)
        /// 往上補舊訊息、重新整理、內容套用後,維持這一列在畫面上的位置。
        case keepVisible(rowID: String)
        /// 貼回頂端(閱讀中,上方 inset 改變後維持貼著頂端)。
        case topEdge
    }

    /// 意圖改變的原因(診斷記錄用,只有類別)。
    public enum Cause: String, Sendable, Equatable {
        case userScrolled, userSent, jumpToLatest, revealRow, opened
    }

    public struct IntentChange: Sendable, Equatable {
        public var from: Intent
        public var to: Intent
        public var cause: Cause

        public init(from: Intent, to: Intent, cause: Cause) {
            self.from = from
            self.to = to
            self.cause = cause
        }
    }

    /// 距底部在這個距離內算「在底部」。
    public static let nearBottomThreshold = 48.0
    /// 離底距離超過這個值才需要再對準底部。
    public static let settleTolerance = 1.0

    public private(set) var intent: Intent = .opening
    /// 最近量到的離底距離(給「跳到最新」按鈕用)。
    public private(set) var distanceFromBottom = 0.0

    private var hasContent = false
    /// 列表內容已追上最後一次時間軸變更(變更先到、內容批次套用後才算追上;沒追上時不處理「維持位置」的待辦)。
    private var isContentCurrent = true
    private var isDragging = false
    private var isKeyboardAnimating = false
    private var isMenuOpen = false
    private var isScrollAnimating = false
    private var firstVisibleRowID: String?
    private var pendingAnimatedBottom = false
    private var pendingRevealRowID: String?
    /// **維持位置的單一機制**:閱讀中內容套用(補讀舊頁、重新整理、Agent 回覆)後,釘住畫面上的那一列。
    /// 釘住期間,內容套用與量測(內容尺寸、列高改變)都讓位置「待維持」,執行端詢問時輸出 `.keepVisible`;
    /// 內容還沒套用(`isContentCurrent` 為 false)時不處理。釘住在使用者碰列表、程式化捲動、回到貼最新或執行端回報錨過期時放開。
    private var holdRowID: String?
    private var holdNeedsKeep = false
    /// 補讀或重新整理的內容套用時,執行端沒給錨就退回畫面上第一列。
    private var pendingFallbackHold = false
    private var pendingTopEdgePin = false
    /// 開啟定位收斂過:有內容且詢問目標時已經在最底(含內容比畫面短、沒有任何捲動可量的情況)。
    private var didSettleOpening = false

    public init() {}

    /// 貼最新(含開啟中):列高改變時底部錨定;跟隨最新的鈕與位移補償都問這個。
    public var isPinnedToLatest: Bool {
        if case .reading = intent { return false }
        return true
    }

    /// 還在開啟中(沒定位過)。
    public var isOpening: Bool { intent == .opening }

    /// 可不可以自動補讀舊頁:開啟定位完成之後。定位完成前列表還停在頂端(甚至還沒有列),
    /// 量到的「接近頂端」不代表使用者讀到了最舊的內容;那時就讀,舊頁會在定位途中併入(#1097)。
    public var allowsAutomaticOlderPage: Bool { intent != .opening || didSettleOpening }

    // MARK: - 位移補償(layout 在列高改變的同一次排版內問,與 `nextTarget` 同一個意圖)

    public func offsetAdjustment(
        rowMinY: Double, oldHeight: Double, newHeight: Double, visibleTop: Double, contentHeight: Double, visibleHeight: Double
    ) -> Double {
        ChatListLayoutMath.offsetAdjustment(
            rowMinY: rowMinY, oldHeight: oldHeight, newHeight: newHeight, visibleTop: visibleTop, contentHeight: contentHeight,
            visibleHeight: visibleHeight, isFollowingLatest: isPinnedToLatest)
    }

    public func invalidatesForSelfSizing(
        oldHeight: Double, newHeight: Double, systemDecision: Bool, contentIsShorterThanVisible: Bool
    ) -> Bool {
        ChatListLayoutMath.invalidatesForSelfSizing(
            oldHeight: oldHeight, newHeight: newHeight, isFollowingLatest: isPinnedToLatest, systemDecision: systemDecision,
            contentIsShorterThanVisible: contentIsShorterThanVisible)
    }

    // MARK: - 事件

    /// 餵事件;只改狀態。意圖有變時回傳變化(給診斷)。
    @discardableResult
    public mutating func receive(_ event: Event) -> IntentChange? {
        let before = intent
        var cause: Cause?
        switch event {
        case .timeline(let update):
            guard !update.changes.isEmpty else { return nil }
            isContentCurrent = false
            switch update.cause {
            case .userSent:
                setPinned()
                cause = .userSent
            case .olderLoaded, .refreshed: pendingFallbackHold = true
            case .agentReply: break
            }
        case .contentApplied(let anchorRowID, let hasContent):
            self.hasContent = hasContent
            isContentCurrent = true
            if case .reading = intent, let rowID = anchorRowID ?? (pendingFallbackHold ? firstVisibleRowID : nil) {
                holdRowID = rowID
                holdNeedsKeep = true
            } else if !isReading {
                releaseHold()
            }
            pendingFallbackHold = false
        case .userBeganDragging:
            isDragging = true
            pendingTopEdgePin = false
            releaseHold()
        case .userEndedDragging(let distance):
            isDragging = false
            cause = applyUserScroll(distance)
        case .userScrolled(let distance):
            cause = applyUserScroll(distance)
        case .measured(let distance):
            distanceFromBottom = distance
            if holdRowID != nil { holdNeedsKeep = true }
            // 開啟中量到已經在最底:開完了(之後視同貼最新)。
            if intent == .opening, hasContent, abs(distance) <= Self.settleTolerance {
                intent = .pinnedToLatest
                cause = .opened
            }
        case .viewportChanged: break
        case .anchorExpired:
            releaseHold()
        case .keyboardAnimation(let isRunning): isKeyboardAnimating = isRunning
        case .menu(let isOpen): isMenuOpen = isOpen
        case .scrollAnimation(let isRunning): isScrollAnimating = isRunning
        case .firstVisibleRowChanged(let id):
            firstVisibleRowID = id
            if case .reading = intent { intent = .reading(anchorRowID: id) }
        case .jumpToLatest:
            setPinned()
            pendingAnimatedBottom = true
            pendingRevealRowID = nil
            cause = .jumpToLatest
        case .revealRow(let rowID):
            intent = .reading(anchorRowID: rowID)
            pendingRevealRowID = rowID
            cause = .revealRow
        case .topInsetChanged(let wasAtTopEdge):
            pendingTopEdgePin = wasAtTopEdge
        }
        guard intent != before, let cause else { return nil }
        return IntentChange(from: before, to: intent, cause: cause)
    }

    // MARK: - 目標

    /// 這一刻要去哪裡(沒有就 `nil`)。`distanceFromBottom` 是執行端剛量到的離底距離:貼最新而且已經在底部就沒有目標,
    /// 所以呼叫端重複詢問、做到回 `nil` 即收斂;一次性的目標(跳到最新、搜尋命中、維持位置)輸出後就清掉。
    /// 拖曳中、鍵盤動畫中、選單開著、程式動畫捲動中先不輸出(待辦留著,放開後再問)。
    public mutating func nextTarget(distanceFromBottom measured: Double) -> Target? {
        guard hasContent, !isDragging, !isKeyboardAnimating, !isMenuOpen, !isScrollAnimating else { return nil }

        if let rowID = pendingRevealRowID {
            clearOneShots()
            return .row(id: rowID, animated: true)
        }
        switch intent {
        case .opening, .pinnedToLatest:
            let animated = pendingAnimatedBottom
            clearOneShots()
            // 動畫的那一次一定輸出;其餘只在離底太遠時輸出,到了就是收斂。
            guard animated || abs(measured) > Self.settleTolerance else {
                didSettleOpening = true
                return nil
            }
            return .bottom(animated: animated)
        case .reading:
            if let rowID = holdRowID {
                // 釘住中:位置由維持錨點決定(它已包含離可見頂端多遠),貼頂不能在它之後把畫面拉去頂端。
                pendingTopEdgePin = false
                guard holdNeedsKeep, isContentCurrent else { return nil }
                holdNeedsKeep = false
                return .keepVisible(rowID: rowID)
            }
            if pendingTopEdgePin {
                pendingTopEdgePin = false
                return .topEdge
            }
            return nil
        }
    }

    // MARK: - 內部

    private var isReading: Bool {
        if case .reading = intent { return true }
        return false
    }

    private mutating func releaseHold() {
        holdRowID = nil
        holdNeedsKeep = false
    }

    private mutating func setPinned() {
        if case .reading = intent { intent = .pinnedToLatest }
        releaseHold()
    }

    /// 使用者手勢造成的位移:離底夠近就是貼最新,否則在閱讀。**唯一由量測改變意圖的地方,而且只在使用者手勢中。**
    private mutating func applyUserScroll(_ distance: Double) -> Cause? {
        distanceFromBottom = distance
        let wasPinned = isPinnedToLatest
        if distance <= Self.nearBottomThreshold {
            intent = .pinnedToLatest
            releaseHold()
        } else {
            intent = .reading(anchorRowID: firstVisibleRowID)
        }
        return wasPinned == isPinnedToLatest ? nil : .userScrolled
    }

    private mutating func clearOneShots() {
        releaseHold()
        pendingAnimatedBottom = false
        pendingRevealRowID = nil
        pendingFallbackHold = false
        pendingTopEdgePin = false
    }
}
