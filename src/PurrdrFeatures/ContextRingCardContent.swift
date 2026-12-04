import Foundation
import PurrdrCore

/// 暫時的空殼(紅燈用)。
struct ContextRingCardContent {
    var usedPercent: Int
    var tokens: (used: Int, limit: Int)?
    var display: PlanUsageModel.Display

    init(usedPercent: Int, tokens: (used: Int, limit: Int)?, display: PlanUsageModel.Display) {
        self.usedPercent = usedPercent
        self.tokens = tokens
        self.display = display
    }

    var percent: Int { 0 }
    var fraction: Double { 0 }
    var amountCaption: LocalizedStringResource { "" }
    var detail: String? { "" }
    var level: AgentProgress.ContextLevel { .normal }
    var accessibilityText: String { "" }
}
