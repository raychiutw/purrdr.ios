import PurrdrNotificationContent
import SwiftUI

/// 狀態的顯示:圖示加文字,不只靠顏色(深淺色與「增加對比」都看得懂)。
extension LiveActivityRowState {
    var symbolName: String {
        switch self {
        case .waiting: "exclamationmark.bubble.fill"
        case .running, .unknown: "ellipsis.circle.fill"
        case .done: "checkmark.circle.fill"
        }
    }

    var label: LocalizedStringResource {
        switch self {
        case .waiting: "Needs you"
        case .running, .unknown: "Working"
        case .done: "Done"
        }
    }

    var color: Color {
        switch self {
        case .waiting: .orange
        case .running, .unknown: .blue
        case .done: .green
        }
    }
}

/// 一列:狀態圖示、Agent 名稱、電腦名稱(可能沒有)、狀態文字。點了開到那個 Agent(「需要你」開到核准卡)。
struct AgentRowView: View {
    let row: LiveActivityRow
    var showsHost = true

    var body: some View {
        Link(destination: LiveActivityLink(row: row).url) {
            HStack(spacing: 8) {
                Image(systemName: row.state.symbolName)
                    .foregroundStyle(row.state.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: LiveActivityRules.agentName(row.agent))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if showsHost, let host = row.host {
                        Text(verbatim: host)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Text(row.state.label)
                    .font(.caption)
                    .foregroundStyle(row.state == .waiting ? Color.orange : Color.secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(LiveActivityRules.agentName(row.agent)), \(String(localized: row.state.label))"))
        }
    }
}

/// 一張卡:最多 5 列,多的一行說明。沒有 Agent 時一句話。
struct AgentCardView: View {
    let content: LiveActivityContentState
    var maximumRows = LiveActivityRules.maximumRows

    var body: some View {
        if content.isEmpty {
            Text("No agents are working")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if content.needsYou > 0 {
                    Text("\(content.needsYou) need you")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                ForEach(content.rows.prefix(maximumRows)) { row in
                    AgentRowView(row: row)
                }
                let extra = content.hidden + max(0, content.rows.count - maximumRows)
                if extra > 0 {
                    Text("+\(extra) more")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
