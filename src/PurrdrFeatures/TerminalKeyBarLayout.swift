import CoreGraphics

/// 終端機按鍵列捲動區的每格寬度(#1504):每格等寬,可視寬度剛好放整數顆,不露出被切半的鍵。
enum TerminalKeyBarLayout {
    /// 鍵面外的邊距(單邊),相鄰的鍵不黏在一起;`TerminalKeyButtonStyle` 與每格寬度的計算共用這個值。
    static let keyOuterInset: CGFloat = 2

    /// `unitWidth` 是單顆鍵的最小格寬(跟字級縮放)。放得下幾顆就放幾顆;連一顆都放不下時一次只顯示一顆、靠捲動。
    static func cellWidth(scrollerWidth: CGFloat, unitWidth: CGFloat) -> CGFloat? {
        guard scrollerWidth > 0, unitWidth > 0 else { return nil }
        let fitting = Int((scrollerWidth / unitWidth).rounded(.down))
        return scrollerWidth / CGFloat(max(1, fitting))
    }

    /// 按鍵列捲動區的寬度:螢幕寬扣左右 14pt 邊距、分隔線 1pt、貼上與鍵盤兩顆(各 44 加兩側外距)。
    static func scrollerWidth(barWidth: CGFloat) -> CGFloat {
        barWidth - 28 - 1 - 2 * (44 + keyOuterInset * 2)
    }
}
