import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 中繼服務頁的用量(purrdr.ios#1332、#1355):今天的免費額度,加每台主機一列近 7 天的小圖;點主機看長條圖(`RelayHostUsagePage`)。
struct RelayUsageSections: View {
    let model: RelayUsageModel

    var body: some View {
        if !model.services.isEmpty {
            Section {
                ForEach(model.services) { service in
                    RelayQuotaRow(service: service, showsAddress: model.services.count > 1, resetDate: model.quotaResetDate)
                }
            } header: {
                Text("Free Quota Today").foregroundStyle(.palette(.inkSecondary))
            }
        }
        if !model.hostRows.isEmpty {
            Section {
                ForEach(model.hostRows) { row in
                    NavigationLink(value: SettingsRoute.relayUsage(row.id)) { RelayHostUsageRow(row: row) }
                        .accessibilityIdentifier("relayUsage.host.\(row.id.uuidString)")
                }
            } header: {
                Text("Hosts · 7 Days").foregroundStyle(.palette(.inkSecondary))
            } footer: { // help:exempt 數字的計算範圍
                RelayUsageFootnote()
            }
        }
    }
}

/// 數字的計算範圍:兩頁同一句。
private struct RelayUsageFootnote: View {
    var body: some View {
        Text("Counts only what this device has read from your hosts.")
            .accessibilityIdentifier("relayUsage.footnote")
    }
}

/// 一個中繼服務今天用掉多少 Cloudflare 免費額度;接近或用滿時多一句提醒。
private struct RelayQuotaRow: View {
    let service: RelayUsageModel.ServiceUsage
    /// 有多個中繼服務時才寫位址,分得出是哪一個。
    let showsAddress: Bool
    let resetDate: Date

    private var resetTime: String { resetDate.formatted(date: .omitted, time: .shortened) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if showsAddress {
                    Text(verbatim: URL(string: service.relayURL)?.host ?? service.relayURL)
                        .font(.subheadline).foregroundStyle(.palette(.inkSecondary))
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: service.usedPercentText).font(.title.weight(.bold)).monospacedDigit()
                    Text("Used").foregroundStyle(.palette(.inkSecondary))
                }
                ProgressView(value: min(service.fraction, 1)).accessibilityHidden(true)
                Text("About \(service.estimatedMessages.formatted()) of \(RelayFreeTier.dailyInboundMessages.formatted()) messages · Resets at \(resetTime)")
                    .font(.footnote).monospacedDigit().foregroundStyle(.palette(.inkSecondary))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("relayUsage.quota")
            switch service.level {
            case .normal:
                EmptyView()
            case .warning:
                CautionLabel { Text("Your relay has used \(Int(service.fraction * 100))% of Cloudflare’s free daily limit.") }
                    .accessibilityIdentifier("relayUsage.warning")
            case .exceeded:
                ErrorLabel(
                    String(localized: "Your relay has reached Cloudflare’s free daily limit. Connections may fail until it resets at \(resetTime)."),
                    area: "RelayUsage", error: ErrorDescriptor(category: "relay_usage", code: "daily_limit_exceeded"))
                    .accessibilityIdentifier("relayUsage.exceeded")
            }
        }
        .padding(.vertical, 4)
    }
}

/// 一台主機一列:名稱、今天的則數與連線中的 App,右邊近 7 天小圖。
private struct RelayHostUsageRow: View {
    let row: RelayUsageModel.HostRow

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.hostName)
                Group {
                    if let usage = row.usage, let today = row.today {
                        Text("Today: \(today.total.formatted()) messages · Connected apps: \(usage.connectedApps)")
                    } else if row.isPending {
                        Text("Loading…")
                    } else {
                        Text("Offline")
                    }
                }
                .font(.footnote).foregroundStyle(.palette(.inkSecondary))
            }
            Spacer(minLength: 8)
            RelayUsageSparkline(content: RelayUsageChartContent(history: row.history, period: .week))
        }
        .accessibilityElement(children: .combine)
    }
}

/// 近 7 天的迷你長條;沒有資料的日子是一小格中性色。
private struct RelayUsageSparkline: View {
    let content: RelayUsageChartContent
    @ScaledMetric(relativeTo: .body) private var height = 32.0

    var body: some View {
        let peak = max(content.days.compactMap(\.counts?.total).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(content.days) { day in
                RoundedRectangle(cornerRadius: 2)
                    .fill(day.counts == nil ? Color.palette(.separator) : .palette(.dataUsageCellular))
                    .frame(width: 8, height: max(3, height * CGFloat(day.counts?.total ?? 0) / CGFloat(peak)))
            }
        }
        .frame(height: height, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

/// 一台主機的中繼用量:近 7 天或 30 天的長條圖、今天的數字、清除這台的記錄。
struct RelayHostUsagePage: View {
    let model: RelayUsageModel
    let hostID: UUID
    let hostName: String
    @State private var period = RelayUsageChartContent.Period.week
    @State private var selectedDate: String?
    @State private var confirmsClear = false

    private var row: RelayUsageModel.HostRow? { model.hostRows.first { $0.id == hostID } }

    var body: some View {
        List {
            if let row {
                Group {
                    Section {
                        chart(RelayUsageChartContent(history: row.history, period: period, selectedDate: selectedDate))
                    } header: {
                        Text("Messages").foregroundStyle(.palette(.inkSecondary))
                    }
                    Section {
                        LabeledContent("Received") { count(row.today?.received, isPending: row.isPending) }
                        LabeledContent("Sent") { count(row.today?.sent, isPending: row.isPending) }
                        LabeledContent("Apps connected") { count(row.usage?.connectedApps, isPending: row.isPending) }
                    } header: {
                        Text("Today").foregroundStyle(.palette(.inkSecondary))
                    } footer: { // help:exempt 數字的計算範圍
                        RelayUsageFootnote()
                    }
                    Section { clearButton }
                }
                .listRow()
            } else if !model.isLoading {
                ContentUnavailableView(
                    "Can’t Read This Host’s Usage", systemImage: "chart.bar",
                    description: Text("Make sure the host is on and connected, then pull down to try again."))
                    .emptyStateLabels()
                    .clearRow()
                    .accessibilityIdentifier("relayUsage.unavailable")
            }
        }
        .appGroupedList()
        .monospacedDigit()
        .overlay { if row == nil && model.isLoading { PageSkeleton(identifier: "relayUsage.loading") } }
        .loadsRelayUsage(model)
        .navigationTitle(hostName)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .accessibilityIdentifier("relayUsage.page")
    }

    /// 今天的一個數字;還在讀寫「載入中」,讀不到寫「沒有資料」,都不寫 0。
    private func count(_ value: Int?, isPending: Bool) -> Text {
        if let value { return Text(value, format: .number) }
        return isPending ? Text("Loading…") : Text("No data")
    }

    @ViewBuilder
    private func chart(_ content: RelayUsageChartContent) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            headline(content)
            // 圖表的期間是分段控制(DESIGN「選擇控制」例外):換期間時圖就在下面跟著變。
            Picker("Period", selection: $period) {
                Text("7 Days").tag(RelayUsageChartContent.Period.week)
                Text("30 Days").tag(RelayUsageChartContent.Period.month)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("relayUsage.period")
            .onChange(of: period) { selectedDate = nil }
            DayBarChart<DataUsageSegment.Kind>(
                bars: content.days.compactMap(Self.bar), selectedID: content.selected?.date, title: String(localized: "Messages"),
                series: { .init(name: $0.title, color: $0.color) }, format: { $0.formatted() }
            ) { date in selectedDate = content.selection(tapping: date) }
                .frame(height: 200)
                .accessibilityIdentifier("relayUsage.chart")
            HStack(spacing: 14) {
                legend(.received, content.headline?.received)
                legend(.sent, content.headline?.sent)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("relayUsage.legend")
        }
        .padding(.vertical, 4)
    }

    /// 標題數字:每天平均,或選到那天的則數。
    private func headline(_ content: RelayUsageChartContent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let date = content.selected.flatMap({ RelayUsageChartContent.displayDate($0.date) }) {
                    Text(date, format: .dateTime.month().day().weekday())
                } else {
                    Text("Daily Average")
                }
            }
            .font(.subheadline).foregroundStyle(.palette(.inkSecondary))
            if let counts = content.headline {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(counts.total, format: .number).font(.title.weight(.bold))
                    Text("messages").foregroundStyle(.palette(.inkSecondary))
                }
            } else {
                Text("No data").font(.title.weight(.bold))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("relayUsage.headline")
    }

    private func legend(_ kind: DataUsageSegment.Kind, _ value: Int?) -> some View {
        ChartLegendItem(name: kind.title, color: kind.color, value: value?.formatted())
    }

    private static func bar(_ day: RelayUsageChartContent.Day) -> DayBarChart<DataUsageSegment.Kind>.Bar? {
        guard let date = RelayUsageChartContent.displayDate(day.date) else { return nil }
        let segments = day.counts.map { [DayBarChart<DataUsageSegment.Kind>.Segment(kind: .received, value: $0.received), .init(kind: .sent, value: $0.sent)] }
        return .init(id: day.date, date: date, segments: segments ?? [], isMissing: day.counts == nil)
    }

    private var clearButton: some View {
        Button("Clear Usage History", role: .destructive) { confirmsClear = true }
            .destructiveListAction()
            .accessibilityIdentifier("relayUsage.clear")
            .confirmationDialog("Clear this host’s usage history on this device?", isPresented: $confirmsClear, titleVisibility: .visible) {
                Button("Clear Usage History", role: .destructive) {
                    selectedDate = nil
                    model.clearHistory(of: hostID)
                }
                .accessibilityIdentifier("relayUsage.clearConfirm")
            }
    }
}

extension View {
    /// 頁面出現、回前景與下拉時讀一次用量(同時只有一次讀取,`RelayUsageModel.load`)。
    func loadsRelayUsage(_ model: RelayUsageModel?) -> some View { modifier(RelayUsageLoading(model: model)) }
}

private struct RelayUsageLoading: ViewModifier {
    let model: RelayUsageModel?
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: scenePhase == .active) { if scenePhase == .active { await model?.load() } }
            .pullToReload { await model?.load() }
    }
}
