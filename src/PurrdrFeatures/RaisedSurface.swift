import SwiftUI

extension View {
    /// 泡泡外的區塊與卡片底(#1560):色票 `surface-raised`;裡面的文字按鈕改用 `accent-text`
    /// (主色綠在這個底上不到 4.5:1)。`bordered` 給「區塊裡再一塊同色區」或玻璃卡片上的列,靠邊線分辨。
    func raisedSurface<S: InsettableShape>(in shape: S, bordered: Bool = false) -> some View {
        tint(.palette(.accentText))
            .background(.palette(.surfaceRaised), in: shape)
            .overlay { if bordered { shape.strokeBorder(.palette(.separator)).allowsHitTesting(false) } }
    }

    func raisedSurface(cornerRadius: CGFloat, bordered: Bool = false) -> some View {
        raisedSurface(in: RoundedRectangle(cornerRadius: cornerRadius), bordered: bordered)
    }
}

extension View {
    /// 展開箭頭是互動提示,一律 `accent-text`(#1560)。
    func accentDisclosureIndicator() -> some View {
        disclosureGroupStyle(AccentDisclosureGroupStyle())
    }
}

/// 展開列:系統 `DisclosureGroup` 的箭頭不跟 tint 與前景色,所以箭頭在這裡畫;整個標頭列是按鈕,展開狀態念給 VoiceOver。
struct AccentDisclosureGroupStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation { configuration.isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    configuration.label
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.palette(.accentText))
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? Text("Expanded") : Text("Collapsed"))
            if configuration.isExpanded {
                configuration.content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
