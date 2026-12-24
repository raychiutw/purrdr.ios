import PurrdrDesign
import SwiftUI

extension View {
    func iconMonochrome() -> some View { tint(.palette(.ink)) }
}

/// 清單內 Label 的圖示一律 `accent-text`(#1376、#1562),文字不變;破壞性動作另有紅色的 label style。
/// 綠色只是預設:Label 自己指定了顏色(狀態、警告、錯誤)時,在那個 Label 加 `.keepsIconColor()`,圖示保留它的顏色。
struct BrandIconLabelStyle: LabelStyle {
    @Environment(\.keepsLabelIconColor) private var keepsOwnColor

    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            if keepsOwnColor {
                configuration.icon
            } else {
                configuration.icon.foregroundStyle(.palette(.accentText))
            }
        }
    }
}

private struct KeepsLabelIconColorKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 這個 Label 自己指定了顏色,`BrandIconLabelStyle` 不要蓋成主色。
    var keepsLabelIconColor: Bool {
        get { self[KeepsLabelIconColorKey.self] }
        set { self[KeepsLabelIconColorKey.self] = newValue }
    }
}

extension View {
    /// 接在自己指定顏色的 `Label` 之後(通常緊跟 `.foregroundStyle(...)`),讓清單的圖示色不蓋掉語意色。
    func keepsIconColor() -> some View { environment(\.keepsLabelIconColor, true) }
}

extension LabelStyle where Self == BrandIconLabelStyle {
    static var brandIcon: BrandIconLabelStyle { BrandIconLabelStyle() }
}

extension View {
    /// 空狀態(`ContentUnavailableView`)維持系統灰:清單的 `.brandIcon` 不染到它的圖示。
    /// 所有 `ContentUnavailableView` 都要接它(`BrandSolidUsageTests.emptyStatesStaySystemGray` 掃描)。
    func emptyStateLabels() -> some View { labelStyle(.automatic) }

    /// 有系統大標題的整頁空狀態(聊天、檔案)要接它:放進捲動容器,放得下就置中、放不下可以捲。
    /// 不接的話,輔助字級時系統大標題與放不下的空狀態會反覆改安全區域、一直重新排版,主執行緒停不下來
    /// (#1580;以 `-UIViewLayoutFeedbackLoopDebuggingThreshold` 抓到 `safeAreaInsetsDidChange` 迴圈)。
    func scrollableEmptyState() -> some View {
        ScrollView { frame(maxWidth: .infinity) }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
    }
}
