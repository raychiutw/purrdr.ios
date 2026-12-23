import SwiftUI

/// 可點列、卡片與縮圖的共用按壓樣式(#234):按下時依 `PressFeedback` 畫中性灰或變暗，不用主色。
struct PressableButtonStyle: ButtonStyle {
    let feedback: PressFeedback
    let cornerRadius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        let highlight = feedback.highlight(isPressed: configuration.isPressed)
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        configuration.label
            .brightness({ if case .dimmed(let amount) = highlight { -amount } else { 0 } }())
            .background {
                if highlight == .neutralFillBehind {
                    // 與清單列按下同一個不透明色(`ListRowSurfaceBackground.pressed`)。
                    shape.fill(.palette(ListRowSurfaceBackground.pressed))
                }
            }
            .overlay {
                switch highlight {
                case .neutralFillOver:
                    // 疊在卡片內容上,要半透明。
                    shape.fill(.palette(.ink).opacity(0.08)).allowsHitTesting(false)
                case .neutralFillBehind, .dimmed, nil:
                    EmptyView()
                }
            }
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    /// 本身沒有底色的列：按下時底下畫中性灰。
    static func pressableRow(cornerRadius: CGFloat = 0) -> PressableButtonStyle {
        PressableButtonStyle(feedback: .row, cornerRadius: cornerRadius)
    }

    /// 自己有不透明底的卡片：按下時疊一層中性灰。
    static func pressableCard(cornerRadius: CGFloat) -> PressableButtonStyle {
        PressableButtonStyle(feedback: .card, cornerRadius: cornerRadius)
    }

    /// 圖片縮圖：按下時變暗。
    static func pressableThumbnail(cornerRadius: CGFloat) -> PressableButtonStyle {
        PressableButtonStyle(feedback: .thumbnail, cornerRadius: cornerRadius)
    }
}
