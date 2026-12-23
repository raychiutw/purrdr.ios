import SwiftMath
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 區塊數學式(#770):不換行,太寬就在自己的容器內橫捲,所以最大字級也不截斷;排版失敗顯示原始碼與原因。
struct MathBlockView: View {
    let latex: String
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 20

    var body: some View {
        if let reason = MathTypesetting.failureReason(for: latex) {
            MathFailureView(source: MathTypesetting.source(latex: latex, display: true), reason: reason)
        } else {
            typeset
        }
    }

    @ViewBuilder
    private var typeset: some View {
        #if canImport(UIKit)
        ScrollView(.horizontal, showsIndicators: false) {
            MathLabel(latex: latex, fontSize: fontSize)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(maxWidth: .infinity, alignment: .leading)
        #else
        MathFailureView(source: MathTypesetting.source(latex: latex, display: true), reason: nil)
        #endif
    }
}

/// 排版失敗:原始碼與原因都留著,內容不會消失。
struct MathFailureView: View {
    let source: String
    let reason: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(source)
                .font(.purrdr(.codeBlock))
                .textSelection(.enabled)
            if let reason {
                Text(String(localized: "Couldn’t typeset this formula: \(reason)"))
                    .font(.caption)
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

#if canImport(UIKit)
/// SwiftMath 的標籤:以自然大小排版,不折行。
private struct MathLabel: UIViewRepresentable {
    let latex: String
    let fontSize: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> MTMathUILabel {
        let label = MTMathUILabel()
        label.textAlignment = .left
        label.isAccessibilityElement = true
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }

    func updateUIView(_ label: MTMathUILabel, context: Context) {
        label.latex = latex
        label.fontSize = fontSize
        label.labelMode = .display
        // 深淺色切換時 body 會重算(讀了 colorScheme),這裡重新解析動態色。
        label.textColor = PaletteToken.ink.uiColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light))
        label.accessibilityLabel = latex
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MTMathUILabel, context: Context) -> CGSize? {
        // iOS 上 `MTMathUILabel` 只覆寫 `intrinsicContentSize`;`sizeThatFits` 是 `UIView` 的預設值(目前的大小,剛建立是零,#1584)。
        uiView.intrinsicContentSize
    }
}
#endif
