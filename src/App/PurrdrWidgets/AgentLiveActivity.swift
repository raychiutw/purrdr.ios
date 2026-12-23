import ActivityKit
import PurrdrDesign
import PurrdrNotificationContent
import SwiftUI
import WidgetKit

/// 鎖定畫面與動態島的即時動態:一張卡看最多 3 個 Agent(每列各自能點,空白處開聊天列表),「需要你」優先;只能點開,沒有任何按鈕動作。
struct AgentLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PurrdrActivityAttributes.self) { context in
            AgentCardView(content: context.state)
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .widgetURL(LiveActivityLink.overviewURL)
                .activityBackgroundTint(nil)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    AgentCardView(content: context.state, maximumRows: LiveActivityRules.maximumRows)
                        .environment(\.colorScheme, .dark)
                }
            } compactLeading: {
                Image(systemName: context.state.needsYou > 0 ? "exclamationmark.bubble.fill" : "ellipsis.circle.fill")
                    .foregroundStyle((context.state.needsYou > 0 ? PaletteColor.statusNeedsYou : .statusWorking).color)
                    .environment(\.colorScheme, .dark)
                    .accessibilityHidden(true)
            } compactTrailing: {
                Text(verbatim: "\(context.state.needsYou > 0 ? context.state.needsYou : context.state.rows.count)")
                    .accessibilityLabel(Text(context.state.needsYou > 0 ? "\(context.state.needsYou) need you" : "\(context.state.rows.count) working"))
            } minimal: {
                Image(systemName: context.state.needsYou > 0 ? "exclamationmark.bubble.fill" : "ellipsis.circle.fill")
                    .foregroundStyle((context.state.needsYou > 0 ? PaletteColor.statusNeedsYou : .statusWorking).color)
                    .environment(\.colorScheme, .dark)
                    .accessibilityLabel(Text(context.state.needsYou > 0 ? "\(context.state.needsYou) need you" : "Agents are working"))
            }
            .widgetURL(LiveActivityLink.overviewURL)
        }
    }
}
