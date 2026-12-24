import PurrdrDesign
import SwiftUI

/// App 版面常數。底色由容器決定(`PurrdrDesign`),畫面不挑底色。
enum AppLayout {
    /// iPad 寬視窗下頁面內容的寬度上限(主機 tab 原本的 720pt)。
    static let pageContentWidth: CGFloat = 720
}

extension View {
    /// grouped 清單／表單套用 App 底色層次;列底由各列的 `listRow()` 決定。
    func appGroupedList() -> some View {
        scrollContentBackground(.hidden)
            .labelStyle(.brandIcon)
            .appContainer(.groupedList)
    }
}

extension View {
    /// 全頁清單在 iPad 寬視窗不拉滿整個螢幕(HIG:內容寬度跟閱讀寬度):上限 `AppLayout.pageContentWidth`、置中,
    /// 兩側露出頁面底色。iPhone 與窄視窗寬度不到上限,等於沒有作用。
    func appPageContentWidth() -> some View {
        frame(maxWidth: AppLayout.pageContentWidth)
            .frame(maxWidth: .infinity)
            .background(.surfaceMark(.pageMargin))
    }
}

extension View {
    /// sheet 內的清單(#614):隱藏清單預設的頁面底,讓 sheet 的系統 Liquid Glass 透出來(半高透出、全高由系統變不透明);
    /// 列底不透明(呼叫端在內容套 `listRow()`,由容器決定):玻璃半透明,列上的次要字對比才固定
    /// (`ListContainerGuardTests`)。玻璃本身仍是系統的。
    func appSheetList() -> some View {
        scrollContentBackground(.hidden)
            .labelStyle(.brandIcon)
            .appContainer(.sheetList)
    }

    /// sheet 清單的區段標題與註腳直接畫在玻璃上,系統的次要灰淺色只有 3.15:1,改用主要文字色。
    func sheetGlassText() -> some View { foregroundStyle(.palette(.ink)) }

    /// 有 detent 的 sheet:只設 `presentationDetents`,不蓋 sheet 的系統玻璃(`GlassLevelUsageTests` 守門)。
    func appSheet(detents: Set<PresentationDetent>) -> some View {
        presentationDetents(detents)
    }

    /// NavigationStack 內容的底色是聊天底(沒有自己底色的空狀態、對話)。
    @ViewBuilder
    func appNavigationBackground() -> some View {
        #if os(iOS)
        containerBackground(.surfaceMark(.base), for: .navigation)
        #else
        self
        #endif
    }
}
