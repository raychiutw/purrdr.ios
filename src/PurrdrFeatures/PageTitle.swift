import SwiftUI
#if os(iOS)
import UIKit
#endif

/// 全 app 共用的「頁面不留小標題」設定(#739,使用者決定:參考 Claude app,頁面頂端往下捲時乾淨、沒有字)。
///
/// 只用系統 API `toolbar(removing: .title)`:大標題照常顯示,往下捲、大標題收合後導覽列中間不再冒出小標題;
/// 標題文字(`navigationTitle`)仍是頁面的 accessibility 標題、返回鈕與 iPad 視窗標題的來源。
/// 實測(iOS 27、iPhone 17)移除的只有「收合後的小標題」,頁面最上面的大標題不受影響;
/// 套在 `.inline` 標題的頁面則整個標題都不顯示,所以 `.inline` 頁面(標題一直在、不是收合出來的)不套,聊天畫面用 `hidesNavigationTitle()`。
///
/// 這個檔案是唯一決定小標題的地方(`PageTitleUsageTests` 守門):每個 `.navigationTitle(` 的頁面,
/// 不是 `.inline`(標題一直在頂端)就要套 `hidesCollapsedTitle()`;聊天畫面套 `hidesNavigationTitle()`。
extension View {
    /// 大標題(或系統自動)的頁面:大標題收合後不留小標題。
    /// - Parameter keepsSidebarTitle: 第一階 tab 在 iPad regular 寬度時,列表欄(sidebar)的系統預設是 inline,
    ///   標題一直在頂端、不是收合出來的;移除會讓整個標題消失,所以這種情況保留。
    func hidesCollapsedTitle(keepsSidebarTitle: Bool = false) -> some View {
        modifier(HidesCollapsedTitle(keepsSidebarTitle: keepsSidebarTitle))
    }

    /// 這頁頂端完全沒有標題(聊天畫面):頁面是 `.inline`,標題文字仍設給 `navigationTitle`(VoiceOver、視窗標題、返回鈕)。
    @ViewBuilder
    func hidesNavigationTitle() -> some View {
        #if os(iOS)
        toolbar(removing: .title)
        #else
        self
        #endif
    }

    /// 同上,但會在同一個畫面上切換:不分支,切換時內容不重建。
    @ViewBuilder
    func hidesNavigationTitle(when hidden: Bool) -> some View {
        #if os(iOS)
        toolbar(removing: hidden ? .title : nil)
        #else
        self
        #endif
    }
}

private struct HidesCollapsedTitle: ViewModifier {
    let keepsSidebarTitle: Bool
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.isSplitViewSidebar) private var isSplitViewSidebar
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        let isSidebarTitle = keepsSidebarTitle && UIDevice.current.userInterfaceIdiom == .pad && (sizeClass == .regular || isSplitViewSidebar)
        content.toolbar(removing: isSidebarTitle ? nil : .title)
        #else
        content
        #endif
    }
}

private struct IsSplitViewSidebarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 這個畫面在兩欄 `NavigationSplitView` 的列表欄(sidebar)裡。列表欄裡的 `horizontalSizeClass` 不一定是 regular
    /// (實測 iPad Pro 11 吋全寬時會是 compact,小標題被誤移除,`IPadSidebarUITests`),所以由放進列表欄的地方明確標出。
    var isSplitViewSidebar: Bool {
        get { self[IsSplitViewSidebarKey.self] }
        set { self[IsSplitViewSidebarKey.self] = newValue }
    }
}
