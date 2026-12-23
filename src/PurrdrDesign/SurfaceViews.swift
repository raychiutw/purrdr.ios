import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 目前位置的容器與底;只有本模組的修飾寫得到。
struct SurfaceContext: Equatable, Sendable {
    /// `nil` 是沒宣告容器。
    var container: Container?
    var backdrop: Backdrop

    static let undeclared = SurfaceContext(nil)

    init(_ container: Container?) {
        self.container = container
        backdrop = Backdrop(container)
    }

    func style(for element: Element) -> SurfaceStyle { surfaceStyle(for: element, on: backdrop, in: container) }

    /// 放元件前呼叫:沒宣告容器是漏掉了呈現根,除錯版直接失敗;正式版照畫帶邊線的安全樣式。
    func requireDeclared() {
        if container == nil {
            assertionFailure("這個畫面的根沒有宣告容器:套 .appAppearance() 或 .appContainer(_:)")
        }
    }

    func inside(_ style: SurfaceStyle) -> SurfaceContext {
        var result = self
        result.backdrop = style.inner
        return result
    }
}

extension EnvironmentValues {
    @Entry var surfaceContext = SurfaceContext.undeclared
}

extension Token {
    var color: Color { TransitionColor(self).color }
    #if canImport(UIKit)
    var uiColor: UIColor { TransitionColor(self).uiColor }
    #endif
}

/// 大面積填色的 tint:App 綠;增加對比是 `accent-text`。系統 tint(`AccentColor`)是細線與文字用的深綠,
/// 開關、分頁列這些填色不能跟著它。
public struct AccentFillStyle: ShapeStyle {
    public init() {}

    static func token(highContrast: Bool) -> Token { highContrast ? .accentText : .accent }

    public func resolve(in environment: EnvironmentValues) -> Color {
        Self.token(highContrast: environment.colorSchemeContrast == .increased).color
    }
}

/// 全 app 的開關:系統開關,開啟底色是 `switch-on`;由 `appContainer` 一併套上。
private struct AppSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.automatic).tint(Token.switchOn.color)
    }
}

extension View {
    /// 宣告「從這裡起是哪一種容器」;頁面、聊天與 grouped 清單一併畫上自己的底。
    public func appContainer(_ container: Container) -> some View {
        modifier(ContainerModifier(container: container)).toggleStyle(AppSwitchStyle())
    }

    /// 卡片與區塊:底色與邊線由所在位置決定,裡面的文字按鈕用 `accent-text`。
    public func card<S: InsettableShape>(_ shape: S) -> some View { modifier(ElementModifier(element: .card, shape: shape)) }

    public func card(cornerRadius: CGFloat) -> some View { card(RoundedRectangle(cornerRadius: cornerRadius)) }

    /// 卡片或列裡再一塊(指令框、選項列):靠邊線分辨。
    public func box<S: InsettableShape>(_ shape: S) -> some View { modifier(ElementModifier(element: .box, shape: shape)) }

    public func box(cornerRadius: CGFloat) -> some View { box(RoundedRectangle(cornerRadius: cornerRadius)) }

    /// 輸入欄。
    public func field<S: InsettableShape>(_ shape: S) -> some View { modifier(ElementModifier(element: .field, shape: shape)) }

    /// 停用與中性控制的填色。
    public func disabledControl<S: InsettableShape>(_ shape: S) -> some View {
        modifier(ElementModifier(element: .disabledControl, shape: shape))
    }

    /// 泡泡(SwiftUI 繪製):畫底並宣告裡面是泡泡。
    public func bubble<S: InsettableShape>(user: Bool, _ shape: S) -> some View {
        modifier(ElementModifier(element: user ? .bubbleUser : .bubbleAgent, shape: shape))
    }

    /// 泡泡底由 UIKit 畫的內容:只宣告裡面是泡泡。
    public func insideBubble(user: Bool) -> some View { modifier(InsideBubbleModifier(user: user)) }

    /// 蓋在內容上的不透明面板。
    public func panel<S: InsettableShape>(_ shape: S) -> some View { modifier(ElementModifier(element: .panel, shape: shape)) }

    /// 面板裡的區段標題:和面板同一個底色,捲動時蓋住下面的列。
    public func panelHeader() -> some View { modifier(PanelHeaderModifier()) }

    /// 小面積的底(`SurfaceMark`)。
    public func surfaceMark<S: Shape>(_ mark: SurfaceMark, in shape: S) -> some View {
        modifier(MarkModifier(mark: mark, shape: shape))
    }
}

extension ShapeStyle where Self == Color {
    public static func surfaceMark(_ mark: SurfaceMark) -> Color { mark.token.color }
}

private struct ContainerModifier: ViewModifier {
    let container: Container

    func body(content: Content) -> some View {
        switch container {
        case .page, .groupedList: content.background(Token.page.color).environment(\.surfaceContext, SurfaceContext(container))
        case .chat: content.background(Token.surfaceChat.color).environment(\.surfaceContext, SurfaceContext(container))
        case .sheetList, .sheet, .glass, .floating: content.environment(\.surfaceContext, SurfaceContext(container))
        }
    }
}

private struct ElementModifier<S: InsettableShape>: ViewModifier {
    let element: Element
    let shape: S
    @Environment(\.surfaceContext) private var context

    func body(content: Content) -> some View {
        context.requireDeclared()
        let style = context.style(for: element)
        return content
            .environment(\.surfaceContext, context.inside(style))
            .modifier(TintModifier(tint: style.tint))
            .background(style.fill.color, in: shape)
            .overlay { if let border = style.border { shape.strokeBorder(border.color).allowsHitTesting(false) } }
    }
}

private struct PanelHeaderModifier: ViewModifier {
    @Environment(\.surfaceContext) private var context

    func body(content: Content) -> some View {
        content.background(context.style(for: .panel).fill.color)
    }
}

private struct MarkModifier<S: Shape>: ViewModifier {
    let mark: SurfaceMark
    let shape: S
    @Environment(\.surfaceContext) private var context

    func body(content: Content) -> some View {
        let style = markStyle(mark, in: context.container)
        content.background(style.fill.color.opacity(style.opacity), in: shape)
    }
}

private struct InsideBubbleModifier: ViewModifier {
    let user: Bool
    @Environment(\.surfaceContext) private var context

    func body(content: Content) -> some View {
        content.environment(\.surfaceContext, context.inside(context.style(for: user ? .bubbleUser : .bubbleAgent)))
    }
}

/// 沒有指定色的元件不動外面的 tint。
private struct TintModifier: ViewModifier {
    let tint: Token?

    func body(content: Content) -> some View {
        if let tint { content.tint(tint.color) } else { content }
    }
}

#if canImport(UIKit)
extension UIColor {
    /// 行內程式碼底(UIKit 繪製的 Markdown)。
    public static func appInlineCode(inBubble: Bool) -> UIColor { inlineCodeToken(inBubble: inBubble).uiColor }

    /// 泡泡底(UIKit 視圖)。
    public static func appBubble(user: Bool) -> UIColor { (user ? Token.bubbleUser : .bubbleAgent).uiColor }

    /// 小面積的底。
    public static func app(_ mark: SurfaceMark) -> UIColor { mark.token.uiColor }
}
#endif
