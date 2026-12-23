import PurrdrDesign
import PurrdrNotificationContent
import SwiftUI

/// 小工具與即時動態用到的顏色角色,和 App 是同一張表(`PurrdrDesign`;值與四種外觀都在那裡)。
/// 暫時出口依名稱取值,#1597 一併改掉。
enum WidgetColor: String {
    case ink
    case inkSecondary = "ink-secondary"
    case statusNeedsYou = "status-needs-you"
    case statusWorking = "status-working"
    case statusIdle = "status-idle"
    case onFill = "on-fill"
    case avatarDotRing = "avatar-dot-ring"

    var color: Color { TransitionPalette.color(rawValue).color }
}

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

    /// 和聊天列同一組角色:需要你、工作中、完成(閒置)。
    var color: Color {
        switch self {
        case .waiting: WidgetColor.statusNeedsYou.color
        case .running, .unknown: WidgetColor.statusWorking.color
        case .done: WidgetColor.statusIdle.color
        }
    }
}

/// 頭像(#1501,與聊天列同款):圓形、Agent 種類的底色、Workspace 縮寫,右下角狀態圓點。
/// 狀態另有文字(列尾與 VoiceOver 句子),圓點只是旁證,整個頭像對輔助技術隱藏。
struct AgentAvatarView: View {
    let row: LiveActivityRow
    // 與聊天列同樣夾住大字級(`AgentStatusAvatar.largestTypeSize` = accessibility1):頭像隨字級放大,但有上限。
    @ScaledMetric(relativeTo: .subheadline) private var side: CGFloat = 30

    var body: some View {
        let style = AgentAvatarStyle.style(forAgent: row.agent)
        Circle()
            .fill(TransitionPalette.color("avatar-\(style.paletteSlot)").color)
            .frame(width: side, height: side)
            .overlay {
                Text(verbatim: row.avatarInitials)
                    .font(.footnote.bold())
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .foregroundStyle(WidgetColor.onFill.color)
            }
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(row.state.color)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(WidgetColor.avatarDotRing.color, lineWidth: 1))
                    .offset(x: 2, y: 2)
            }
            .padding(.trailing, 2)
            .accessibilityHidden(true)
    }
}

/// 一列:頭像、Tab 名稱、「主機 · Workspace · Agent 短名」、狀態文字。每一列各自能點:
/// 開到那個聊天(「需要你」且有核准卡開到核准卡)。後台沒帶名稱時退回 Agent 全名與主機。
struct AgentRowView: View {
    let row: LiveActivityRow
    var showsHost = true

    var body: some View {
        let text = LiveActivityRules.text(for: row, showsHost: showsHost)
        Link(destination: LiveActivityLink(row: row).url) {
            HStack(spacing: 8) {
                // 字級上限套在外層(同聊天列 `AvatarBox` 的做法):`@ScaledMetric` 要在被夾住的環境裡讀,內層的 modifier 夾不到它。
                AgentAvatarView(row: row)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: text.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WidgetColor.ink.color)
                        .lineLimit(1)
                    if !text.detail.isEmpty {
                        Text(verbatim: text.detail)
                            .font(.caption2)
                            .foregroundStyle(WidgetColor.inkSecondary.color)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Text(row.state.label)
                    .font(.caption)
                    .foregroundStyle((row.state == .waiting ? WidgetColor.statusNeedsYou : .inkSecondary).color)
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
                .foregroundStyle(WidgetColor.inkSecondary.color)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if content.needsYou > 0 {
                    // 標題開聊天列表。
                    Link(destination: LiveActivityLink.overviewURL) {
                        Text("\(content.needsYou) need you")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(WidgetColor.statusNeedsYou.color)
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
                        .foregroundStyle(WidgetColor.inkSecondary.color)
                }
            }
        }
    }
}
