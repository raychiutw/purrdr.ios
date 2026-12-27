import PurrdrDesign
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
struct MathLabel: UIViewRepresentable {
    let latex: String
    let fontSize: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// 解析走色票的唯一入口(含增加對比與 elevated),不自己挑色值(#1610)。
    static func textColor(base: UITraitCollection, colorScheme: ColorScheme, contrast: ColorSchemeContrast) -> UIColor {
        PaletteColor.ink.uiColor.resolvedColor(with: base.modifyingTraits { traits in
            traits.userInterfaceStyle = colorScheme == .dark ? .dark : .light
            traits.accessibilityContrast = contrast == .increased ? .high : .normal
        })
    }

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
        // MTMathUILabel 畫的時候才取色、外觀切換不一定重畫,所以讀外觀讓 SwiftUI 重跑這裡、指定解析好的顏色。
        label.textColor = Self.textColor(base: label.traitCollection, colorScheme: colorScheme, contrast: contrast)
        label.accessibilityLabel = latex
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MTMathUILabel, context: Context) -> CGSize? {
        // iOS 上 `MTMathUILabel` 只覆寫 `intrinsicContentSize`;`sizeThatFits` 是 `UIView` 的預設值(目前的大小,剛建立是零,#1584)。
        uiView.intrinsicContentSize
    }
}
#endif
