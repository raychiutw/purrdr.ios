import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 聊天泡泡(#1559):使用者訊息是 App 綠泡泡;Agent 只有連續文字段是灰泡泡(哪些段由核心的 `Markdown.segments` 決定)。
/// 泡泡是內容自己的背景,不改列表的列結構(ADR-0014);內距是一般版面內距,量測高度本來就包含它。
enum ChatBubbleKind {
    case user, agent

    var fill: PaletteToken { self == .user ? .bubbleUser : .bubbleAgent }
    var ink: PaletteToken { self == .user ? .onBubbleUser : .onBubbleAgent }
    /// 選取範圍與連結:綠泡泡上的綠看不見,用泡泡上的字色。
    var tint: PaletteToken { self == .user ? .onBubbleUser : .accentText }
}

enum ChatBubbleMetrics {
    static let horizontalPadding: CGFloat = 14
    static let verticalPadding: CGFloat = 9
    static let cornerRadius: CGFloat = 18
}

extension View {
    func chatBubble(_ kind: ChatBubbleKind) -> some View {
        foregroundStyle(.palette(kind.ink))
            .tint(.palette(kind.tint))
            .padding(.horizontal, ChatBubbleMetrics.horizontalPadding)
            .padding(.vertical, ChatBubbleMetrics.verticalPadding)
            .background { ChatBubbleBackground(kind: kind) }
    }
}

#if canImport(UIKit)
/// 泡泡底用 UIKit 視圖,iOS 專用測試才量得到它在聊天列表裡的位置。
final class ChatBubbleBackgroundView: UIView {
    var kind: ChatBubbleKind = .agent {
        didSet { backgroundColor = kind.fill.uiColor }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.cornerRadius = ChatBubbleMetrics.cornerRadius
        layer.cornerCurve = .continuous
        backgroundColor = kind.fill.uiColor
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

private struct ChatBubbleBackground: UIViewRepresentable {
    let kind: ChatBubbleKind

    func makeUIView(context: Context) -> ChatBubbleBackgroundView { ChatBubbleBackgroundView() }

    func updateUIView(_ view: ChatBubbleBackgroundView, context: Context) { view.kind = kind }
}
#else
private struct ChatBubbleBackground: View {
    let kind: ChatBubbleKind

    var body: some View {
        RoundedRectangle(cornerRadius: ChatBubbleMetrics.cornerRadius).fill(.palette(kind.fill))
    }
}
#endif
