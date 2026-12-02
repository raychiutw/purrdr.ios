import PurrdrCore
import SwiftUI

/// 用量圓環卡(#743、DESIGN.md「用量圓環卡」):全 app 唯一的方案用量格式,主機頁用量區與聊天面板共用。
///
/// 大圓環,中央是百分比與「已用」或「剩餘」(依設定);圓環下方是用量週期(粗體)與重置時間。
/// 顏色依已用比例:一般、70% 起橙、85% 起紅(`AccessibleColors.planUsage`),數字另寫在中央與 VoiceOver 句子,不只靠顏色。
/// 放在 List 的一列裡(列本身就是圓角卡片),圓環大小跟字級縮放、寬度有上限,iPad 寬視窗不拉成超寬;文字可折行、不截斷。
struct UsageRingCard: View {
    let content: UsageRingCardContent
    @ScaledMetric(relativeTo: .largeTitle) private var diameter: CGFloat = 132
    @ScaledMetric(relativeTo: .largeTitle) private var lineWidth: CGFloat = 13

    private var row: PlanUsageRow { content.row }

    var body: some View {
        VStack(spacing: 10) {
            if let title = row.group.title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondaryText)
                    .multilineTextAlignment(.center)
            }
            ring
            Text(row.period.name)
                .font(.headline)
                .multilineTextAlignment(.center)
            if let resetsAt = row.resetsAt, !row.hasReset {
                Text("Resets \(resetsAt, format: UsageRingCardContent.resetFormat(resetsAt))")
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: content.accessibilityText))
    }

    /// 中央:百分比與已用或剩餘;重置時間已過的只寫「已重置」。
    @ViewBuilder
    private var centerText: some View {
        if row.hasReset {
            Text("Reset")
                .font(.title2.bold())
                .minimumScaleFactor(0.5)
        } else {
            VStack(spacing: 0) {
                Text(verbatim: "\(row.percent)%")
                    .font(.largeTitle.bold().monospacedDigit())
                    .minimumScaleFactor(0.5)
                Text(content.amountCaption)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(AccessibleColors.usageTrack, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(row.fraction, 0), 1))
                .stroke(AccessibleColors.planUsage(row.level).color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            centerText
                .padding(lineWidth + 4)
        }
        // 最大字級時圓環比列還寬就縮到列寬(保持正圓),文字不被切。
        .frame(maxWidth: diameter)
        .aspectRatio(1, contentMode: .fit)
    }
}
