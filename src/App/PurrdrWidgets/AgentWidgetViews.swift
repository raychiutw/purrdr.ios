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

/// 一列:狀態圖示、Tab 名稱、「主機 · Workspace · Agent 短名」、狀態文字。每一列各自能點:
/// 開到那個聊天(「需要你」且有核准卡開到核准卡)。後台沒帶名稱時退回 Agent 全名與主機。
struct AgentRowView: View {
    let row: LiveActivityRow
    var showsHost = true

    var body: some View {
        let text = LiveActivityRules.text(for: row, showsHost: showsHost)
        Link(destination: LiveActivityLink(row: row).url) {
            HStack(spacing: 8) {
                Image(systemName: row.state.symbolName)
                    .foregroundStyle(row.state.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: text.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if !text.detail.isEmpty {
                        Text(verbatim: text.detail)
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
            .accessibilityLabel(Text(verbatim: [text.title, text.detail, String(localized: row.state.label)].filter { !$0.isEmpty }.joined(separator: ", ")))
        }
    }
}

/// 一張卡:最多 3 列,多的一行說明。沒有 Agent 時一句話。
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
                    // 標題開聊天列表。
                    Link(destination: LiveActivityLink.overviewURL) {
                        Text("\(content.needsYou) need you")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                let shown = Array(content.rows.prefix(maximumRows))
                let showsHost = LiveActivityRules.showsHost(in: shown)
                ForEach(shown) { row in
                    AgentRowView(row: row, showsHost: showsHost)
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
