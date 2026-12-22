import Foundation

/// 聊天列表自訂 layout 的位置計算(ADR-0014):插入、往上補舊訊息與列高改變時，同一次排版內補好捲動位置。純數學，不依賴 UIKit。
public enum ChatListLayoutMath {
    /// 某一列的高度從 `oldHeight` 變成 `newHeight` 時，同一次排版內要補的 contentOffset 位移。
    ///
    /// 跟隨最新：底部錨定，補上可捲動範圍的增量。閱讀中：頂緣在可見頂端上方的列(含跨過頂端、往上捲時剛進畫面才量到的列)
    /// 往上長，補整個差值;頂緣看得到的列往下長。正在讀的內容與它上方因此不動(#765)。
    /// `contentHeight` 是這次變動前的內容高度。
    public static func offsetAdjustment(
        rowMinY: Double, oldHeight: Double, newHeight: Double, visibleTop: Double,
        contentHeight: Double, visibleHeight: Double, isFollowingLatest: Bool
    ) -> Double {
        let heightChange = newHeight - oldHeight
        guard heightChange != 0 else { return 0 }
        if isFollowingLatest {
            let scrollableBefore = max(0, contentHeight - visibleHeight)
            let scrollableAfter = max(0, contentHeight + heightChange - visibleHeight)
            return scrollableAfter - scrollableBefore
        }
        return rowMinY < visibleTop ? heightChange : 0
    }

    /// 列量到實際高度時要不要讓 layout 重算並補位移:閱讀中高度變了一律要;跟隨最新時照系統判斷
    /// (一律重算會讓最大字級的問題卡點不到選項,ADR-0014)。
    /// 內容比可見範圍矮(貼底位移 > 0)時,高度只要變了也要重算:貼底位移只在重排時決定,系統判斷不重排就會讓位移過期(cell 停在錯的位置)。
    public static func invalidatesForSelfSizing(
        oldHeight: Double, newHeight: Double, isFollowingLatest: Bool, systemDecision: Bool, contentIsShorterThanVisible: Bool = false
    ) -> Bool {
        systemDecision || (newHeight != oldHeight && (!isFollowingLatest || contentIsShorterThanVisible))
    }

    /// 一列在內容座標的上下緣。
    public struct RowFrame: Sendable, Equatable {
        public var id: String
        public var minY: Double
        public var maxY: Double

        public init(id: String, minY: Double, maxY: Double) {
            self.id = id
            self.minY = minY
            self.maxY = maxY
        }
    }

    /// 閱讀的錨(維持位置、量位移用):頂緣在可見範圍內的第一列;沒有時(一列比畫面高)用跨過可見頂緣的那一列。
    /// 跨過頂緣的列量到實際高度時往上長,不能當錨。
    public static func readingAnchor(in rows: [RowFrame], visibleTop: Double, visibleBottom: Double = .infinity) -> RowFrame? {
        let visibleRows = rows.filter { $0.maxY > visibleTop && $0.minY < visibleBottom }.sorted { $0.minY < $1.minY }
        return visibleRows.first { $0.minY >= visibleTop } ?? visibleRows.first
    }

    /// 內容比可見範圍矮時，整份內容往下推多少，讓內容貼著底部(短對話貼著輸入列)。
    public static func bottomAnchorShift(contentHeight: Double, visibleHeight: Double) -> Double {
        max(0, visibleHeight - contentHeight)
    }

    /// 捲到最底時的 contentOffset.y(含上下 inset;內容不足一屏時停在頂端 inset)。
    public static func bottomOffset(contentHeight: Double, boundsHeight: Double, insetTop: Double, insetBottom: Double) -> Double {
        max(-insetTop, contentHeight + insetBottom - boundsHeight)
    }

    /// 捲到某一列時的 contentOffset.y:該列底緣停在可見底緣,不超過內容底端,內容不足一屏時停在頂端 inset。
    public static func offsetShowingRowBottom(
        rowMaxY: Double, boundsHeight: Double, insetTop: Double, insetBottom: Double, contentHeight: Double
    ) -> Double {
        let limit = bottomOffset(contentHeight: contentHeight, boundsHeight: boundsHeight, insetTop: insetTop, insetBottom: insetBottom)
        return min(limit, max(-insetTop, rowMaxY + insetBottom - boundsHeight))
    }

    /// 程式捲動最多動畫跨過幾個畫面高;更遠就直接跳到目的地。
    /// 動畫途中 UIKit 要為經過的每一列配置 cell 並自適應高度(沒量過的列一列幾 ms 到幾十 ms),長對話在 XXXL 字級會一次卡住上百 ms。
    public static let maximumAnimatedScreens = 3.0

    /// 這次程式捲動要不要用動畫:決策者想要動畫、而且距離不遠才用。
    public static func animatesJump(wanted: Bool, distance: Double, visibleHeight: Double) -> Bool {
        wanted && abs(distance) <= maximumAnimatedScreens * max(visibleHeight, 1)
    }

    /// 往上補舊訊息、內容變動後，讓錨點列維持在畫面上原本的位置時的 contentOffset.y。
    public static func offsetKeepingRow(newRowMinY: Double, distanceFromVisibleTop: Double, insetTop: Double) -> Double {
        newRowMinY - distanceFromVisibleTop - insetTop
    }
}

/// 往上讀舊訊息的觸發規則(#473 沿用;#487 從舊捲動規則搬到核心)。
public enum ChatListOlderPageTrigger {
    /// 距頂端 ≤ 1 個畫面高時,使用者拖動過就讀;沒拖動過時只有內容還不夠填滿(量得到排版之後)才自動讀,而且最多 `autoLoadLimit` 頁
    /// (整份都是工具步驟時摺起來的高度很短,不能一路讀到檔案開頭)。
    public static func wantsOlderPage(
        distanceFromTop: Double, containerHeight: Double, contentHeight: Double,
        userHasDragged: Bool, autoLoadedPages: Int, autoLoadLimit: Int
    ) -> Bool {
        guard distanceFromTop <= containerHeight else { return false }
        if userHasDragged { return true }
        return contentHeight > 0 && containerHeight > 0 && autoLoadedPages < autoLoadLimit
    }
}

/// 列表延伸到玻璃導覽列、橫幅與輸入列底下時,交給 `contentInset` 的上下留白(DESIGN.md:內容從玻璃底下捲過去)。
public enum ChatListInsetMath {
    /// 列表框與「避開玻璃控制後的安全區域框」(同一個座標系)的差;安全區域框超出列表時不出現負值。
    public static func insets(listMinY: Double, listMaxY: Double, safeMinY: Double, safeMaxY: Double) -> (top: Double, bottom: Double) {
        (max(0, safeMinY - listMinY), max(0, listMaxY - safeMaxY))
    }
}
