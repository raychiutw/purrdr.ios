import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 清單列底(#1558、#1562),聊天列表與設定各頁共用:grouped 清單一般是 `surface-list`(淺色同搜尋框的灰,淺色增加對比是白);
/// 寬視窗聊天列表的選取列用 `surface-selected`;白底清單(`appSheetList`)是 `surface-field`。
enum ListRowSurface {
    static func token(isSelected: Bool) -> PaletteToken { isSelected ? .surfaceSelected : .surfaceList }
}

extension View {
    /// 套在清單「內容」上(每一列與區段);加在 `List` 本身沒有作用。內層自己指定 `listRowBackground` 的透明列不受影響。
    /// 用哪個顏色由清單容器決定(`appGroupedList()`／`appSheetList()`),呼叫端不選(`ListContainerGuardTests`)。
    func listRowSurface() -> some View { modifier(ListRowSurfaceModifier()) }
}

private struct ListRowSurfaceModifier: ViewModifier {
    @Environment(\.listRowSurfaceToken) private var token

    func body(content: Content) -> some View {
        content
            .listRowBackground(ListRowSurfaceBackground(token: token))
            .labeledContentStyle(ListRowLabeledContentStyle())
    }
}

private struct ListRowSurfaceTokenKey: EnvironmentKey {
    /// 容器沒設定時當 grouped 清單。
    static let defaultValue = PaletteToken.surfaceList
}

extension EnvironmentValues {
    /// 清單容器決定的列底:grouped 是 `surface-list`;白底(sheet)在淺色增加對比時白列會消失,所以是 `surface-field`。
    var listRowSurfaceToken: PaletteToken {
        get { self[ListRowSurfaceTokenKey.self] }
        set { self[ListRowSurfaceTokenKey.self] = newValue }
    }
}

/// 系統 `LabeledContent` 的值是半透明的次要色,在灰列底上只有約 3:1,換成色票的 `ink-secondary`;版面仍是系統的。
struct ListRowLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            configuration.content.foregroundStyle(.palette(.inkSecondary))
        } label: {
            // 名稱下的副標(例如登入方式的 email)也是系統次要色,一起換。
            configuration.label.foregroundStyle(.palette(.ink), .palette(.inkSecondary))
        }
        .labeledContentStyle(.automatic)
    }
}

/// 自訂 `listRowBackground` 會蓋掉系統的點按高亮(#1558),所以列底自己接 cell 的 highlighted 狀態。
struct ListRowSurfaceBackground: View {
    let token: PaletteToken

    static let pressed = PaletteToken.separator

    var body: some View {
        #if canImport(UIKit)
        Representable(token: token)
        #else
        token.color
        #endif
    }

    #if canImport(UIKit)
    private struct Representable: UIViewRepresentable {
        let token: PaletteToken

        func makeUIView(context: Context) -> HighlightingView { HighlightingView() }

        func updateUIView(_ view: HighlightingView, context: Context) { view.normal = token.uiColor }
    }

    /// SwiftUI 的列底拿不到按下狀態,所以向上找到所在的 cell、觀察它的 `isHighlighted`。
    private final class HighlightingView: UIView {
        var normal: UIColor = .clear { didSet { update() } }
        private var isPressed = false { didSet { update() } }
        private var observation: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var ancestor = superview
            while let view = ancestor, !(view is UICollectionViewCell) { ancestor = view.superview }
            observation = (ancestor as? UICollectionViewCell)?.observe(\.isHighlighted, options: [.initial, .new]) { [weak self] cell, _ in
                MainActor.assumeIsolated { self?.isPressed = cell.isHighlighted }
            }
        }

        private func update() {
            // 用色票的不透明值:系統 `separator` 色是半透明的,墊在列上幾乎看不出按下。
            backgroundColor = isPressed ? ListRowSurfaceBackground.pressed.values.uiColor : normal
        }
    }
    #endif
}
