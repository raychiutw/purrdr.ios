import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

extension View {
    /// 清單列(#1558、#1562):底色由清單容器決定,呼叫端只說有沒有選取。
    /// 套在清單「內容」上(每一列與區段);加在 `List` 本身沒有作用。
    public func listRow(selected: Bool = false) -> some View { modifier(ListRowModifier(selected: selected)) }

    /// 透明列(自己畫卡片的列、置中的空狀態):不畫列底,裡面的元件仍看到清單本身的底。
    public func clearRow() -> some View { modifier(ClearRowModifier()) }
}

private struct ListRowModifier: ViewModifier {
    let selected: Bool
    @Environment(\.surfaceContext) private var context

    func body(content: Content) -> some View {
        context.requireDeclared()
        // 列底看的是容器(grouped 或 sheet),不是外面已經疊了什麼。
        let style = surfaceStyle(for: selected ? .selectedRow : .listRow, on: Backdrop(context.container), in: context.container)
        return content
            .environment(\.surfaceContext, context.inside(style))
            .listRowBackground(ListRowBackground(fill: style.fill))
            .labeledContentStyle(ListRowLabeledContentStyle())
    }
}

private struct ClearRowModifier: ViewModifier {
    @Environment(\.surfaceContext) private var context

    func body(content: Content) -> some View {
        content
            .environment(\.surfaceContext, SurfaceContext(context.container))
            .listRowBackground(Color.clear)
    }
}

/// 系統 `LabeledContent` 的值是半透明的次要色,在灰列底上只有約 3:1,換成色票的 `ink-secondary`;版面仍是系統的。
private struct ListRowLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            configuration.content.foregroundStyle(Token.inkSecondary.color)
        } label: {
            // 名稱下的副標改不到(階層色無效),由呼叫端指定 `ink-secondary`。
            configuration.label
        }
        .labeledContentStyle(.automatic)
    }
}

/// 自訂 `listRowBackground` 會蓋掉系統的點按高亮(#1558),所以列底自己接 cell 的 highlighted 狀態。
private struct ListRowBackground: View {
    let fill: Token

    var body: some View {
        #if canImport(UIKit)
        Representable(fill: fill)
        #else
        fill.color
        #endif
    }

    #if canImport(UIKit)
    private struct Representable: UIViewRepresentable {
        let fill: Token

        func makeUIView(context: Context) -> HighlightingView { HighlightingView() }

        func updateUIView(_ view: HighlightingView, context: Context) { view.fill = fill }
    }
    #endif
}

#if canImport(UIKit)
/// SwiftUI 的列底拿不到按下狀態,所以向上找到所在的 cell、觀察它的 `isHighlighted`。
private final class HighlightingView: UIView {
    var fill: Token? { didSet { update() } }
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
        guard let normal = fill?.uiColor else { return }
        backgroundColor = isPressed ? UIColor.pressedRow(over: normal) : normal
    }
}

extension UIColor {
    /// 按下的列:系統 `separator` 色(半透明)疊在實際的列底上,合成不透明色。
    static func pressedRow(over fill: UIColor) -> UIColor {
        UIColor { traits in
            let value = UIColor.separator.resolvedColor(with: traits).rgba
                .over(fill.resolvedColor(with: traits).rgba)
            return UIColor(red: value.red, green: value.green, blue: value.blue, alpha: 1)
        }
    }

    private var rgba: RGBA {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return RGBA(red: red, green: green, blue: blue, alpha: alpha)
    }
}
#endif
