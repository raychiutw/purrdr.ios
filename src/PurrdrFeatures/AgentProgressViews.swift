import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

extension PlanUsageLevel {
    /// 方案用量三級的色票(`usage-*`)。
    var token: PaletteColor {
        switch self {
        case .ample: .usageAmple
        case .low: .usageLow
        case .depleted: .usageDepleted
        }
    }
}

extension AgentProgress.ContextLevel {
    /// 圓環的顏色(唯一對應,色票):與方案用量同一組低飽和級距(#389)——正常綠、70% 起棕橘、85% 起紅。
    /// 只用在圖形;百分比文字維持一般文字色(DESIGN.md「狀態色」:顏色只上符號與圓點)。
    var tint: AnyShapeStyle {
        switch self {
        case .normal: AnyShapeStyle(.palette(.usageAmple))
        case .warning: AnyShapeStyle(.palette(.usageLow))
        case .critical: AnyShapeStyle(.palette(.usageDepleted))
        }
    }
}

struct TodoRow: View {
    let todo: AgentProgress.Todo

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            switch todo.status {
            case .completed:
                Image(systemName: "checkmark.square.fill").foregroundStyle(.palette(.inkSecondary))
            case .inProgress:
                Image(systemName: "square").foregroundStyle(.palette(.ink))
            case .pending:
                Image(systemName: "square").foregroundStyle(.palette(.inkSecondary))
            }
            Text(todo.text)
                .strikethrough(todo.status == .completed)
                .foregroundStyle(todo.status == .completed ? AnyShapeStyle(.palette(.inkSecondary)) : AnyShapeStyle(.palette(.ink)))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(todo.text), \(statusText)"))
    }

    private var statusText: String {
        switch todo.status {
        case .completed: String(localized: "Completed")
        case .inProgress: String(localized: "In progress")
        case .pending: String(localized: "Not started")
        }
    }
}
