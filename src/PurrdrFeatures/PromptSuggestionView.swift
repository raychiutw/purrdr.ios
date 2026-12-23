import PurrdrAgentFeatures
import SwiftUI

/// 輸入列上方的建議卡(#121、#123、#240、#382):Claude Code 回完一輪後輸入列裡的灰色「下一句」。
///
/// - 與輸入卡片同一種 regular Liquid Glass(`floatingGlass`;輸入列把兩者放進同一個 `GlassEffectContainer`,間距 8pt),
///   圓角 20pt 與輸入卡片同心;「減少透明度」時退回不透明系統底加 `.separator` 邊。
/// - 固定一行內容(主要色,無圖示與小標,#992),右側 tinted 膠囊「填入」(主色字)。整張卡是一顆按鈕(≥ 44pt),
///   點了只填入輸入框、不送出。
/// - AX 字級完整換行、「填入」換到下方(#249);鍵盤讓位時(`isCompact`,#196)一律一行(AX 字級也是,否則高度超出
///   `ComposerKeyboardLayout.compactHeight` 的估算),「填入」留在右側,上下內距歸零。
/// - VoiceOver 念「建議：<內容>，填入」。
struct PromptSuggestionView: View {
    let suggestion: String
    var isCompact = false
    let accept: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let cornerRadius: CGFloat = 20

    /// 內容的行數上限(#992):固定一行;只有完整卡片的 AX 字級完整換行(DESIGN.md「支援到 AX5 不截斷」),
    /// 鍵盤讓位的一行版(`isCompact`)永遠一行。
    static func lineLimit(for size: DynamicTypeSize, isCompact: Bool) -> Int? {
        size.isAccessibilitySize && !isCompact ? nil : 1
    }

    /// 「填入」膠囊的淡綠底:`accent-text` 疊在卡片底上的不透明度(同色的字對它要到門檻,`AccessibleColorsTests`)。
    static let fillInTintOpacity = 0.1

    var body: some View {
        Button(action: accept) {
            // AX 字級的完整卡片：「填入」換到內容下方，內容才有整寬可換行(並排時被擠到截字,#249)。
            let layout = !isCompact && dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                PromptSuggestionText(suggestion: suggestion, isCompact: isCompact)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Fill In")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.palette(.accentText))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.palette(.accentText).opacity(Self.fillInTintOpacity), in: Capsule())
            }
            // 一行的高度(也是觸控目標的 44pt)與讓位規則的估算一致。
            .frame(maxWidth: .infinity, minHeight: ComposerKeyboardLayout.compactHeight, alignment: .leading)
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, isCompact ? 0 : 6)
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow(cornerRadius: Self.cornerRadius))
        .floatingGlass(in: RoundedRectangle(cornerRadius: Self.cornerRadius))
        .accessibilityLabel(Text("Suggestion: \(suggestion), Fill In"))
        .accessibilityHint(Text("Puts the suggestion in the message box without sending it."))
        .accessibilityIdentifier("conversation.suggestion")
    }
}

/// 建議卡裡的建議文字(獨立出來讓 iOS 測試量測渲染高度,#992)。
struct PromptSuggestionText: View {
    let suggestion: String
    var isCompact = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Text(verbatim: suggestion)
            .font(.subheadline)
            .foregroundStyle(.palette(.ink))
            .lineLimit(PromptSuggestionView.lineLimit(for: dynamicTypeSize, isCompact: isCompact))
            .multilineTextAlignment(.leading)
    }
}
