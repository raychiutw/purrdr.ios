import PurrdrDesign
import SwiftUI

/// 還沒送進對話的訊息共用的泡泡外觀(spec #336):與已送出相同的使用者泡泡加虛線框(#1559)。
/// 離線佇列(#301)、做完再送(#305)都用它,只差標籤與動作;狀態與問題由泡泡外的圖示和文字說明,不靠顏色。
struct PendingBubbleBody: View {
    let text: String
    /// 做完再送的送出順序(1 起算);其他沒有編號。
    var number: Int?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let number {
                Text(verbatim: "\(number)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }
            Text(text)
                .multilineTextAlignment(.leading)
        }
        .chatBubble(.user)
        .overlay {
            RoundedRectangle(cornerRadius: ChatBubbleMetrics.cornerRadius, style: .continuous)
                .strokeBorder(.palette(.onBubbleUser), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }
}

/// 一則待送訊息的一列:靠右的虛線泡泡加下方的標籤與動作(`footer`)。
struct PendingBubbleRow<Footer: View>: View {
    let text: String
    let bubbleLabel: Text
    @ViewBuilder let footer: Footer

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            PendingBubbleBody(text: text)
                .accessibilityLabel(bubbleLabel)
                .bubbleWidthLimit(.user)
            footer
                .font(.caption)
                .tint(.palette(.accentText))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}
