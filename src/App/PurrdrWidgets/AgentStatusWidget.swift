import PurrdrNotificationContent
import SwiftUI
import WidgetKit

/// 桌面小工具:和即時動態同一份內容(app 寫進 App Group,過期的列在顯示時拿掉)。
struct AgentStatusEntry: TimelineEntry {
    let date: Date
    let content: LiveActivityContentState
}

struct AgentStatusProvider: TimelineProvider {
    private let store: any LiveActivitySnapshotSharing = UserDefaultsLiveActivitySnapshot()

    func placeholder(in context: Context) -> AgentStatusEntry {
        AgentStatusEntry(date: .now, content: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (AgentStatusEntry) -> Void) {
        completion(entry(at: .now))
    }

    /// 現在一份,之後每個列到期的時間點各一份(到期的列自己消失,不必等 app 開);app 內容有變時會要求重載。
    func getTimeline(in context: Context, completion: @escaping (Timeline<AgentStatusEntry>) -> Void) {
        let now = Int(Date.now.timeIntervalSince1970)
        let stored = store.load()
        let expiries = (stored?.rows ?? []).map(LiveActivityRules.expiry(of:)).filter { $0 > now }.sorted()
        var entries = [entry(at: .now)]
        for expiry in Set(expiries).sorted().prefix(8) {
            entries.append(entry(at: Date(timeIntervalSince1970: TimeInterval(expiry))))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    private func entry(at date: Date) -> AgentStatusEntry {
        AgentStatusEntry(date: date, content: LiveActivityRules.visible(store.load(), now: Int(date.timeIntervalSince1970)))
    }
}

struct AgentStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AgentStatusEntry

    var body: some View {
        AgentCardView(content: entry.content, maximumRows: family == .systemSmall ? 3 : LiveActivityRules.maximumRows)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // 整張只能點開:有「需要你」開到第一個需要你的 Agent,否則開 app。
            .widgetURL(entry.content.rows.first.map { LiveActivityLink(row: $0).url } ?? LiveActivityLink.overviewURL)
            // palette:exempt 桌面小工具的底由系統決定(著色模式會換掉)
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct AgentStatusWidget: Widget {
    let kind = "AgentStatus"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AgentStatusProvider()) { entry in
            AgentStatusWidgetView(entry: entry)
        }
        .configurationDisplayName(Text("Agents"))
        .description(Text("See which agents need you."))
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
