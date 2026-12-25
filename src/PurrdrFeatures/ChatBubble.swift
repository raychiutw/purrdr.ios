import PurrdrDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 聊天泡泡(#1559):使用者訊息是綠色泡泡(`bubble-user`);Agent 只有連續文字段是灰泡泡(哪些段由核心的 `Markdown.segments` 決定)。
/// 泡泡是內容自己的背景,不改列表的列結構(ADR-0014);內距是一般版面內距,量測高度本來就包含它。
enum ChatBubbleKind {
    case user, agent

    var isUser: Bool { self == .user }
    var ink: PaletteColor { self == .user ? .onBubbleUser : .onBubbleAgent }
    /// 選取範圍與連結:綠泡泡上的綠看不見,用泡泡上的字色。
    var tint: PaletteColor { self == .user ? .onBubbleUser : .accentText }
}

enum ChatBubbleMetrics {
    static let horizontalPadding: CGFloat = 14
    static let verticalPadding: CGFloat = 9
    static let cornerRadius: CGFloat = 18

    /// 泡泡(含內距)最寬佔聊天內容寬的比例(定案稿:Agent 88%、使用者 80%);程式碼、表格、卡片用全寬。
    static func maximumWidth(_ kind: ChatBubbleKind, contentWidth: CGFloat) -> CGFloat {
        contentWidth * (kind == .agent ? 0.88 : 0.8)
    }
}

extension View {
    func chatBubble(_ kind: ChatBubbleKind) -> some View {
        foregroundStyle(.palette(kind.ink))
            .tint(.palette(kind.tint))
            .padding(.horizontal, ChatBubbleMetrics.horizontalPadding)
            .padding(.vertical, ChatBubbleMetrics.verticalPadding)
            .background { ChatBubbleBackground(kind: kind) }
            .insideBubble(user: kind.isUser)
    }

    /// 套用泡泡寬度上限。要放在拿得到整個聊天內容寬的位置(不能在扣掉 Spacer 的 HStack 裡)。
    func bubbleWidthLimit(_ kind: ChatBubbleKind) -> some View {
        BubbleWidthLayout(kind: kind) { self }
    }
}

/// 把父層給的寬度縮成上限後交給泡泡,自己的大小就是泡泡的大小。
private struct BubbleWidthLayout: Layout {
    let kind: ChatBubbleKind

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        var limited = proposal
        limited.width = proposal.width.map { ChatBubbleMetrics.maximumWidth(kind, contentWidth: $0) }
        return subviews.first?.sizeThatFits(limited) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

#if canImport(UIKit)
/// 泡泡底用 UIKit 視圖,iOS 專用測試才量得到它在聊天列表裡的位置。
final class ChatBubbleBackgroundView: UIView {
    var kind: ChatBubbleKind = .agent {
        didSet { backgroundColor = .appBubble(user: kind.isUser) }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.cornerRadius = ChatBubbleMetrics.cornerRadius
        layer.cornerCurve = .continuous
        backgroundColor = .appBubble(user: kind.isUser)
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
        Color.clear.bubble(user: kind.isUser, RoundedRectangle(cornerRadius: ChatBubbleMetrics.cornerRadius))
    }
}
#endif
