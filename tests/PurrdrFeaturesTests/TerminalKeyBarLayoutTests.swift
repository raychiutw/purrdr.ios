import CoreGraphics
import Testing
@testable import PurrdrFeatures

/// #1504:按鍵列每格寬度與每頁顆數。
struct TerminalKeyBarLayoutTests {
    private let defaultUnit: CGFloat = 62

    /// 螢幕寬 → 一頁顆數(預設字級)。375 是最窄的支援機型,esc、tab、enter、ctrl 要不捲就看得到。
    @Test(arguments: [(375.0, 4), (393.0, 4), (402.0, 4), (430.0, 4), (440.0, 5), (320.0, 3)])
    func keysPerPage(barWidth: Double, expected: Int) throws {
        let scroller = TerminalKeyBarLayout.scrollerWidth(barWidth: barWidth)
        let cell = try #require(TerminalKeyBarLayout.cellWidth(scrollerWidth: scroller, unitWidth: defaultUnit))
        #expect(Int((scroller / cell).rounded()) == expected)
        // 剛好放整數顆,不切鍵;鍵面不小於 44。
        #expect(abs(cell * (scroller / cell).rounded() - scroller) < 0.001)
        #expect(cell - TerminalKeyBarLayout.keyOuterInset * 2 >= 44)
    }

    @Test func largeTextShowsOneKeyAtATime() throws {
        let scroller = TerminalKeyBarLayout.scrollerWidth(barWidth: 402)
        let cell = try #require(TerminalKeyBarLayout.cellWidth(scrollerWidth: scroller, unitWidth: 220))
        #expect(cell == scroller)
    }

    @Test func unmeasuredWidthGivesNoCell() {
        #expect(TerminalKeyBarLayout.cellWidth(scrollerWidth: 0, unitWidth: 62) == nil)
    }
}
