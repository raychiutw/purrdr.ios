import SwiftUI

/// 引導與指令區塊的間距與外框(#1563,DESIGN「新增主機引導」)。
enum GuideMetrics {
    /// 卡片內距。
    static let cardPadding: CGFloat = 16
    static let cardCornerRadius: CGFloat = 18
    /// 相鄰卡片之間。
    static let cardSpacing: CGFloat = 16
}

extension View {
    /// 引導、指令與說明的卡片(#1563)。底由容器決定(`CardSurface`,和清單列底同一套),呼叫端不選。
    func guideCard() -> some View {
        padding(GuideMetrics.cardPadding)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerCardSurface(cornerRadius: GuideMetrics.cardCornerRadius)
    }

    /// 卡片或清單列裡的指令框(#1563):底與外面同色階,深色時靠邊線分辨。
    func commandBox() -> some View {
        padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .raisedSurface(cornerRadius: 12, bordered: true)
    }
}

/// 步驟清單的編號圓點:`accent` 底配 `on-accent` 字,大小跟字級。
struct StepNumber: View {
    let number: Int
    @ScaledMetric(relativeTo: .footnote) private var size = 26.0

    var body: some View {
        Text(verbatim: "\(number)")
            .font(.footnote.bold())
            .foregroundStyle(.palette(.onAccent))
            .frame(width: size, height: size)
            .background(.palette(.accent), in: .circle)
            .accessibilityHidden(true)
    }
}

/// 一步:編號加內容(#1563)。大字級時編號放在內容上面,並排會把文字擠窄;編號的放大有上限。
struct NumberedStep<Content: View>: View {
    let number: Int
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            StepNumber(number: number)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            content
        }
    }
}
