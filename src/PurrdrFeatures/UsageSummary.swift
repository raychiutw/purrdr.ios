import Foundation
import PurrdrCore

/// 聊天與 Pane 終端機右上用量環的摘要(#513、#1500):固定只取這個聊天的 Context,方案用量在用量 sheet 裡看。
///
/// 等級沿用 context 的門檻(70% 起橙、85% 起紅);數字與 VoiceOver 句子跟著「已用／剩餘」設定。
public struct UsageSummary: Equatable, Sendable {
    /// 依「已用／剩餘」設定顯示的整數百分比。
    public var percent: Int
    public var display: PlanUsageModel.Display
    public var level: AgentProgress.ContextLevel

    /// 環的填滿比例(0～1),與顯示的數字一致。
    public var fraction: Double { Double(min(max(percent, 0), 100)) / 100 }

    /// 環的來源名稱(只有 Context),VoiceOver 與「⋯」選單副標共用(#1500)。
    public static var sourceName: String { String(localized: "Context") }

    /// 「⋯」選單用量項的副標:「Context 93%」。
    public var menuSubtitle: String { "\(Self.sourceName) \(percent)%" }

    /// VoiceOver:「用量:Context 21%」;顯示剩餘時是「用量:Context 79% 剩餘」。
    public var accessibilityText: String {
        let name = Self.sourceName
        return display == .used
            ? String(localized: "Usage: \(name) \(percent)%")
            : String(localized: "Usage: \(name) \(percent)% left")
    }

    /// - Parameters:
    ///   - contextUsed: context 已用百分比(沒讀到是 `nil`)。
    ///   - display: 「已用／剩餘」設定。
    /// - Returns: 讀不到 Context 時是 `nil`(環留空、不顯示數字)。
    public static func make(contextUsed: Int?, display: PlanUsageModel.Display) -> UsageSummary? {
        guard let contextUsed else { return nil }
        let used = min(max(contextUsed, 0), 100)
        return UsageSummary(
            percent: display == .used ? used : 100 - used, display: display,
            level: AgentProgress(contextPercent: used).contextLevel)
    }
}
