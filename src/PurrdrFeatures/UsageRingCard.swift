import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 用量圓環卡(#743、DESIGN.md「用量圓環卡」):全 app 唯一的用量格式,主機頁用量區與聊天面板共用;
/// 聊天面板的 Context 也是它(#873,`init(context:)`)。
///
/// 大圓環,中央是百分比與「已用」或「剩餘」(依設定);圓環下方是用量週期(或「Context」,粗體)與重置時間(或 token 數)。
/// 顏色依已用比例:一般、70% 起橙、85% 起紅(色票 `usage-*`),數字另寫在中央與 VoiceOver 句子,不只靠顏色。
/// 放在 List 的一列裡(列本身就是圓角卡片),圓環大小跟字級縮放、寬度有上限,iPad 寬視窗不拉成超寬;文字可折行、不截斷。
struct UsageRingCard: View {
    private enum Source {
        case plan(UsageRingCardContent)
        case context(ContextRingCardContent)
    }

    private let source: Source
    @ScaledMetric(relativeTo: .largeTitle) private var diameter: CGFloat = 132
    @ScaledMetric(relativeTo: .largeTitle) private var lineWidth: CGFloat = 13

    init(content: UsageRingCardContent) { source = .plan(content) }
    init(context: ContextRingCardContent) { source = .context(context) }

    var body: some View {
        VStack(spacing: 10) {
            if case .plan(let content) = source, let title = content.row.group.title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.palette(.inkSecondary))
                    .multilineTextAlignment(.center)
            }
            ring
            Text(name)
                .font(.headline)
                .multilineTextAlignment(.center)
            footnote
        }
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
    }

    private var name: LocalizedStringResource {
        switch source {
        case .plan(let content): content.row.period.name
        case .context: "Context"
        }
    }

    private var accessibilityText: String {
        switch source {
        case .plan(let content): content.accessibilityText
        case .context(let content): content.accessibilityText
        }
    }

    @ViewBuilder
    private var footnote: some View {
        switch source {
        case .plan(let content):
            if let resetsAt = content.row.resetsAt, !content.row.hasReset {
                secondary(Text("Resets \(resetsAt, format: UsageRingCardContent.resetFormat(resetsAt))"))
            }
        case .context(let content):
            if let detail = content.detail {
                secondary(Text(verbatim: detail))
            }
        }
    }

    private func secondary(_ text: Text) -> some View {
        text
            .font(.subheadline)
            .foregroundStyle(.palette(.inkSecondary))
            .multilineTextAlignment(.center)
    }

    /// 中央:百分比與已用或剩餘;重置時間已過的只寫「已重置」。
    @ViewBuilder
    private var centerText: some View {
        switch source {
        case .plan(let content) where content.row.hasReset:
            Text("Reset")
                .font(.title2.bold())
                .minimumScaleFactor(0.5)
        case .plan(let content):
            amount(percent: content.row.percent, caption: content.amountCaption)
        case .context(let content):
            amount(percent: content.percent, caption: content.amountCaption)
        }
    }

    private func amount(percent: Int, caption: LocalizedStringResource) -> some View {
        VStack(spacing: 0) {
            Text(verbatim: "\(percent)%")
                .font(.largeTitle.bold().monospacedDigit())
                .minimumScaleFactor(0.5)
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(.palette(.inkSecondary))
        }
    }

    private var fraction: Double {
        switch source {
        case .plan(let content): content.row.fraction
        case .context(let content): content.fraction
        }
    }

    private var tint: AnyShapeStyle {
        switch source {
        case .plan(let content): AnyShapeStyle(content.row.level.token.color)
        case .context(let content): content.level.tint
        }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(.palette(.usageTrack), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            centerText
                .padding(lineWidth + 4)
        }
        // 最大字級時圓環比列還寬就縮到列寬(保持正圓),文字不被切。
        .frame(maxWidth: diameter)
        .aspectRatio(1, contentMode: .fit)
    }
}
