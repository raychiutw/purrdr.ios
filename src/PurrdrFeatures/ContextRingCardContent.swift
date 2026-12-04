import Foundation
import PurrdrCore

/// 聊天面板「這個聊天」的 Context 圓環卡內容(純值,#873):與方案用量同一種用量圓環卡(`UsageRingCard(context:)`)。
/// 中央百分比依「已用／剩餘」設定,圓環跟著顯示的數字;顏色依已用比例(70% 起橙、85% 起紅,與顯示方式無關);
/// 下方說明是已用／視窗大小 tokens(查得到上限才有)。
struct ContextRingCardContent {
    var usedPercent: Int
    var tokens: (used: Int, limit: Int)?
    var display: PlanUsageModel.Display
    /// token 數的縮寫格式(84K／8.4萬)依地區;測試固定地區。
    var locale: Locale

    init(usedPercent: Int, tokens: (used: Int, limit: Int)?, display: PlanUsageModel.Display, locale: Locale = .autoupdatingCurrent) {
        self.usedPercent = usedPercent
        self.tokens = tokens
        self.display = display
        self.locale = locale
    }

    private var clampedUsed: Int { min(max(usedPercent, 0), 100) }

    /// 中央顯示的百分比(已用或剩餘)。
    var percent: Int { display == .remaining ? 100 - clampedUsed : clampedUsed }

    /// 圓環填滿的比例,跟著中央的數字。
    var fraction: Double { Double(percent) / 100 }

    /// 中央百分比下方的小字:「已用」或「剩餘」。
    var amountCaption: LocalizedStringResource { display == .remaining ? "left" : "used" }

    /// 下方說明:已用／視窗大小 tokens。
    var detail: String? {
        guard let tokens else { return nil }
        let style = IntegerFormatStyle<Int>(locale: locale).notation(.compactName)
        return String(localized: "\(tokens.used.formatted(style)) of \(tokens.limit.formatted(style)) tokens")
    }

    /// 顏色分級依已用比例。
    var level: AgentProgress.ContextLevel { AgentProgress(contextPercent: clampedUsed).contextLevel }

    /// VoiceOver 讀成一句完整的話:「Context, 已用 42%, 84K／200K tokens」。
    var accessibilityText: String {
        var parts = [String(localized: "Context")]
        parts.append(display == .remaining ? String(localized: "\(percent)% left") : String(localized: "\(percent)% used"))
        if let detail { parts.append(detail) }
        return parts.joined(separator: ", ")
    }
}
