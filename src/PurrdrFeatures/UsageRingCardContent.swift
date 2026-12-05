import Foundation
import PurrdrAgentFeatures
import PurrdrCore

/// 一張用量圓環卡的內容(純值,#743):主機頁用量區與聊天面板共用。
/// 一個用量週期一張;顯示「已用／剩餘」依全域設定,顏色分級依已用比例(`PlanUsageRow.level`)。
struct UsageRingCardContent: Equatable, Identifiable {
    var agentName: String
    /// UI 測試識別用的 Agent 代號(`planUsageKey`)。
    var agentKey = ""
    var row: PlanUsageRow
    var display: PlanUsageModel.Display

    var id: PlanUsageRow.ID { row.id }

    /// 中央百分比下方的小字:「已用」或「剩餘」。
    var amountCaption: LocalizedStringResource { display == .remaining ? "left" : "used" }

    /// VoiceOver 讀成一句完整的話:「Claude Code, 7 天, 已用 28%, 週六 07:00 重設」。
    /// 有模型群組(Antigravity)時加在週期前面。
    var accessibilityText: String {
        var parts = [agentName]
        if let group = row.group.title { parts.append(String(localized: group)) }
        parts.append(String(localized: row.period.name))
        if row.hasReset {
            parts.append(String(localized: "Reset"))
            return parts.joined(separator: ", ")
        }
        parts.append(display == .remaining ? String(localized: "\(row.percent)% left") : String(localized: "\(row.percent)% used"))
        if let resetsAt = row.resetsAt {
            parts.append(String(localized: "Resets \(resetsAt.formatted(Self.resetFormat(resetsAt)))"))
        }
        return parts.joined(separator: ", ")
    }

    /// 一天內只顯示時間，否則加上星期。時間依裝置地區與 12/24 小時制。
    static func resetFormat(_ date: Date, now: Date = Date()) -> Date.FormatStyle {
        date.timeIntervalSince(now) < PlanUsage.Period.day ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute()
    }
}

extension PlanUsageModel {
    /// 主機頁用量區的圓環卡(週期順序固定)。
    var cards: [UsageRingCardContent] {
        rows.map { UsageRingCardContent(agentName: agent.planUsageName, agentKey: agent.planUsageKey, row: $0, display: display) }
    }

    /// 這台主機有多個 Agent 時才出現 Agent 選擇。
    var showsAgentPicker: Bool { agents.count > 1 }
}
