import SwiftUI

/// 清單裡的一般動作列(#638、spec #634):文字是 `ink`、圖示是 App 綠(#1376、#1562;深色用 `accent-text`,一般深色同值,增加對比時不會變成深綠)。
///
/// SwiftUI 的 List 會把 Button 整個染成 app 主色,一頁動作列就整片綠。HIG 要求主色節制使用,
/// 所以主色只留給主要動作(`filledProminentButtonStyle`)、連結、勾選／選取與狀態圖示;
/// 一般動作列(顯示歡迎頁、評分、支援、拷貝、重試…)明確指定顏色,不吃 List 的 tint。
/// 破壞性動作(role: .destructive)不套這個,另有色票 `destructive` 的規則(#639)。
struct ListActionLabelStyle: LabelStyle {
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title.foregroundStyle(.palette(.ink))
        } icon: {
            configuration.icon.foregroundStyle(colorScheme == .dark ? .palette(.accentText) : .palette(.accent))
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
