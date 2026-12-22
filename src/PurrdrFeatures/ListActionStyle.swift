import SwiftUI

/// 清單列前圖示的綠只有這一條規則(#1376、#1562),動作列與導覽列(`BrandIconLabelStyle`)共用:
/// App 綠;深色用 `accent-text`(一般深色同值,深色增加對比是亮綠,不是 `accent` 的深綠)。
struct ListIconTint: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        environment.colorScheme == .dark ? PaletteToken.accentText.color : PaletteToken.accent.color
    }
}

/// 清單裡的一般動作列(#638、spec #634):文字是 `ink`、圖示是 `ListIconTint`。
///
/// SwiftUI 的 List 會把 Button 整個染成 app 主色,一頁動作列就整片綠。HIG 要求主色節制使用,
/// 所以主色只留給主要動作(`filledProminentButtonStyle`)、連結、勾選／選取與狀態圖示;
/// 一般動作列(顯示歡迎頁、評分、支援、拷貝、重試…)明確指定顏色,不吃 List 的 tint。
/// 破壞性動作(role: .destructive)不套這個,另有色票 `destructive` 的規則(#639)。
struct ListActionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title.foregroundStyle(.palette(.ink))
        } icon: {
            configuration.icon.foregroundStyle(ListIconTint())
        }
    }
}

/// 清單內破壞性動作(#639):文字與圖示同一種紅:色票 `destructive`。
/// 系統 `role: .destructive` 的紅(#FF453A)在深色卡片上只有約 4.1:1,文字要 4.5:1,所以改用色票;
/// role 保留,VoiceOver 與系統行為不變。
struct DestructiveListActionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title.foregroundStyle(.palette(.destructive))
        } icon: {
            configuration.icon.foregroundStyle(.palette(.destructive))
        }
    }
}

extension View {
    /// 加在 List 內的破壞性 Button(`role: .destructive`)上。
    func destructiveListAction() -> some View {
        tint(.palette(.destructive)).foregroundStyle(.palette(.destructive)).labelStyle(DestructiveListActionLabelStyle())
    }
}

extension View {
    /// 加在 List 內的一般動作 Button 上(只有文字的按鈕靠 tint、有圖示的靠 label style)。
    func listAction() -> some View {
        tint(.palette(.ink)).labelStyle(ListActionLabelStyle())
    }
}

extension View {
    /// 左滑的紅色動作(移除、關閉通知…):`badge` 紅底白字。接在 `swipeActions` 裡的按鈕上。
    func redSwipeAction() -> some View { tint(WhiteTextFill.badge.color) }
}
