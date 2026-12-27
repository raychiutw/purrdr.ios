import Accessibility
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 流量 tab 的入口:進頁面時才建立 model。
struct DataUsageScreen: View {
    @State private var model: DataUsageModel

    init(make: () -> DataUsageModel) {
        _model = State(wrappedValue: make())
    }

    var body: some View {
        DataUsageView(model: model)
    }
}

/// 流量頁(#354、spec #337、#500、DESIGN.md「數據用量」)。
///
/// 共用頂列:大標題「流量」,右側單顆電腦圖示圓鈕(篩選主機,預設所有主機,篩選時右上角有小圓點),沒有「＋」;
/// 往下滑大標題收成置中小標題。整頁是系統 List,由上到下:兩個卡片底色摘要方塊、期間與分類(系統 bordered 膠囊)、30 天長條圖、各主機的用量、重設統計與說明。
public struct DataUsageView: View {
    @Bindable var model: DataUsageModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var optionsSheet: OptionsSheet?
    @State private var confirmsReset = false
    @State private var selectedDate: Date?
    init(model: DataUsageModel) {
        self.model = model
    }

    enum OptionsSheet: String, Identifiable {
        case period, category
        var id: String { rawValue }
    }

    public var body: some View {
        // 整頁是系統 List(inset grouped):摘要方塊、膠囊在不帶底的列,圖表、主機、重設是系統列與 section(分隔線、
        // 列尾 >、按壓態與註腳都由系統給)。上方起點由共用頂列給。
        List {
            Section {
                summaryTiles.plainRow()
                chips.plainRow()
            }
            if model.hasNoRecordedData {
                // 統計還沒開始:系統空狀態,不只寫在註腳(#626)。
                Section {
                    ContentUnavailableView(
                        "No Traffic Yet", systemImage: "chart.bar",
                        description: Text("Once Purrdr talks to your hosts, the data it sends and receives shows up here."))
                        .emptyStateLabels()
                        .accessibilityIdentifier("dataUsage.empty")
                        .plainRow()
                } footer: {
                    footnote
                }
            } else {
                Group {
                    Section { chartCard }
                    hostsSection
                    Section {
                        resetButton
                    } footer: {
                        footnote
                    }
                }
                .listRow()
            }
        }
        .appGroupedList()
        .appPageContentWidth()
        .accessibilityIdentifier("dataUsage.page")
        .topBarPage(topBarContent)
        .sheet(item: $optionsSheet) { sheet in
            DataUsageOptionsSheet(model: model, sheet: sheet)
                .interruptionTask()
        }
        // 主機明細是下一頁(#619):列尾 > 往右 push,左上「<」返回,tab bar 保留。
        .navigationDestination(for: DataUsageHostRoute.self) { route in
            DataUsageHostPage(model: model, hostID: route.hostID)
        }
        // 只在前景每 2 秒重讀(#498):進背景不再讓整頁失效;回前景先重讀一次再繼續。
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            model.refresh()
            await model.run()
        }
    }

    private var topBarContent: TopBarContent {
        TopBarContent(
            tab: .traffic, title: "Traffic",
            hostScope: TopBarHostScope(filteredHostName: model.hosts.first { $0.id == model.host }?.name),
            hostMenu: AnyView(DataUsageHostMenu(model: model)),
            hostIdentifier: "dataUsage.host",
            plus: nil)
    }

    // MARK: - 摘要

    private var summaryTiles: some View {
        HStack(spacing: 12) {
            SummaryTile(title: "This Launch", summary: model.sinceLaunch, identifier: "dataUsage.sinceLaunch")
            SummaryTile(title: "Today", summary: model.today, identifier: "dataUsage.today")
        }
        // 兩張卡一樣高(大字級下文字折行數不同時,以較高的那張為準)。
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 膠囊

    private var chips: some View {
        // 膠囊文字不折行;大字級一行放不下時改成直向排列。
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { chipButtons; Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: 8) { chipButtons }
        }
    }

    @ViewBuilder
    private var chipButtons: some View {
        ChipButton(title: model.period.title, hint: "Period", identifier: "dataUsage.period") { optionsSheet = .period }
        ChipButton(title: model.category.title, hint: "Category", identifier: "dataUsage.category") { optionsSheet = .category }
    }

    // MARK: - 長條圖

    private var chartCard: some View {
        let bars = model.bars
        return VStack(alignment: .leading, spacing: 12) {
            legend(for: bars)
            DayBarChart<DataUsageSegment.Kind>(
                bars: bars.map { bar in .init(id: bar.day, date: bar.date, segments: bar.segments.map { .init(kind: $0.kind, value: $0.bytes) }) },
                selectedID: model.selectedBar?.day, title: String(localized: "Traffic"),
                series: { .init(name: $0.title, color: $0.color) }, format: DataUsageFormat.bytes
            ) { day in model.selectBar(day: day) }
                .frame(height: 200)
                .accessibilityIdentifier("dataUsage.chart")
            selectionDetail
        }
    }

    private func legend(for bars: [DataUsageBar]) -> some View {
        let kinds = Set(bars.flatMap { $0.segments.map(\.kind) })
        let shown = model.category.legendKinds.filter { $0 != .other || kinds.contains($0) }
        return HStack(spacing: 14) {
            ForEach(shown, id: \.self) { kind in
                ChartLegendItem(name: kind.title, color: kind.color)
            }
        }
        .accessibilityIdentifier("dataUsage.legend")
    }

    @ViewBuilder
    private var selectionDetail: some View {
        if let bar = model.selectedBar {
            VStack(alignment: .leading, spacing: 2) {
                Text(bar.date, format: .dateTime.month().day().weekday())
                    .font(.subheadline.weight(.semibold))
                Text(DataUsageFormat.bytes(bar.total)).font(.subheadline)
                ForEach(bar.segments, id: \.kind) { segment in
                    if model.category != .total {
                        Text(verbatim: "\(segment.kind.title) \(DataUsageFormat.bytes(segment.bytes))")
                            .font(.caption).foregroundStyle(.palette(.inkSecondary))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("dataUsage.selection")
        } else {
            Text("Tap a bar to see that day.")
                .font(.caption).foregroundStyle(.palette(.inkSecondary))
        }
    }

    // MARK: - 主機

    @ViewBuilder
    private var hostsSection: some View {
        let rows = model.hostRows
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    NavigationLink(value: DataUsageHostRoute(hostID: row.id)) { HostUsageRow(row: row) }
                        .accessibilityIdentifier("dataUsage.host.\(row.id)")
                }
            } header: {
                Text(model.period.hostsHeader)
            }
        }
    }

    // MARK: - 重設與說明

    private var resetButton: some View {
        Button("Reset Statistics", role: .destructive) { confirmsReset = true }
            .accessibilityIdentifier("dataUsage.reset")
            .destructiveListAction()
            .frame(maxWidth: .infinity, alignment: .center)
            // 確認對話框掛在觸發的按鈕上,錨定在按鈕(#625)。
            .confirmationDialog("Reset Statistics?", isPresented: $confirmsReset, titleVisibility: .visible) {
                Button("Reset Statistics", systemImage: "trash", role: .destructive) { model.reset() }
                    .accessibilityIdentifier("dataUsage.resetConfirm")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This clears all traffic recorded on this device.")
            }
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Counts only the data Purrdr sends to and receives from your hosts.")
            if let since = model.countingSince {
                Text("Stored on this device only, counting since \(since.formatted(date: .abbreviated, time: .omitted)).")
            } else {
                Text("Stored on this device only.")
            }
        }
        .accessibilityIdentifier("dataUsage.footnote")
    }
}

/// 流量頁點一台主機的目的地。
struct DataUsageHostRoute: Hashable {
    var hostID: String
}

// MARK: - 元件

/// 電腦圖示點開的主機選單內容:所有主機或某一台(主機選擇維持選單,DESIGN.md「選擇控制」例外)。
private struct DataUsageHostMenu: View {
    @Bindable var model: DataUsageModel

    var body: some View {
        Picker(selection: selection) {
            Text("All Hosts").tag(HostSelection?.none)
            ForEach(model.hosts) { option in
                HostMenuLabel(option).tag(HostSelection?.some(option.id))
            }
        } label: {
            Text("Host")
        }
        .pickerStyle(.inline)
    }

    private var selection: Binding<HostSelection?> {
        Binding { model.host } set: { model.selectHost($0) }
    }
}

/// 摘要方塊(卡片底色,內容層不用玻璃):總量與一行行動網路。
private struct SummaryTile: View {
    let title: LocalizedStringKey
    let summary: DataUsageSummary
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.palette(.inkSecondary))
            Text(DataUsageFormat.bytes(summary.total))
                .font(.title.weight(.bold)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text("Cellular \(DataUsageFormat.bytes(summary.cellular))")
                .font(.caption).foregroundStyle(.palette(.inkSecondary)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .card(RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
}

private extension View {
    /// List 裡不帶底與分隔線的列(摘要方塊、膠囊):內容自己負責底色。
    func plainRow() -> some View {
        clearRow()
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
    }
}

/// 期間與分類的選單膠囊:顯示目前的值加 ▾,點了開勾選列 sheet。
private struct ChipButton: View {
    let title: LocalizedStringKey
    let hint: LocalizedStringKey
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.subheadline).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold)).foregroundStyle(.palette(.inkSecondary)).accessibilityHidden(true)
            }
        }
        .secondaryInlineButton(size: .compact)
        .accessibilityHint(Text("Double-tap to change."))
        .accessibilityIdentifier(identifier)
    }
}

private struct HostUsageRow: View {
    let row: DataUsageHostRow

    var body: some View {
        HStack(spacing: 12) {
            HostIconBadge(row.icon, diameter: 32)
            VStack(alignment: .leading, spacing: 1) {
                if row.isDeleted {
                    Text("Deleted Host")
                } else {
                    Text(verbatim: row.name)
                }
                if row.cellular > 0 {
                    Text("Cellular \(DataUsageFormat.bytes(row.cellular))")
                        .font(.caption).foregroundStyle(.palette(.inkSecondary))
                }
            }
            Spacer(minLength: 8)
            Text(DataUsageFormat.bytes(row.bytes.total)).foregroundStyle(.palette(.inkSecondary)).monospacedDigit()
        }
    }
}

/// 期間與分類的勾選列 sheet(DESIGN.md「選擇控制」「選單膠囊」)。
private struct DataUsageOptionsSheet: View {
    @Bindable var model: DataUsageModel
    let sheet: DataUsageView.OptionsSheet
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    switch sheet {
                    case .period:
                        Picker("Period", selection: $model.period) {
                            ForEach(DataUsagePeriod.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .accessibilityIdentifier("dataUsage.periodOptions")
                    case .category:
                        Picker("Category", selection: $model.category) {
                            ForEach(DataUsageCategory.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .accessibilityIdentifier("dataUsage.categoryOptions")
                    }
            
                }
                .listRow()
            }
            .appGroupedList()
            .navigationTitle(sheet == .period ? Text("Period") : Text("Category"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { SheetCloseToolbar() }
        }
        .appSheet(detents: [.medium])
    }
}

/// 點一台主機:收到、送出、行動網路與 30 天合計(下一頁,#619)。
private struct DataUsageHostPage: View {
    let model: DataUsageModel
    let hostID: String

    var body: some View {
        let detail = model.detail(forHost: hostID)
        let row = model.hostRows.first { $0.id == hostID }
        List {
            Group {
                Section {
                    LabeledContent("Received", value: DataUsageFormat.bytes(detail?.received ?? 0))
                    LabeledContent("Sent", value: DataUsageFormat.bytes(detail?.sent ?? 0))
                    LabeledContent("Cellular", value: DataUsageFormat.bytes(detail?.cellular ?? 0))
                } header: {
                    Text(model.period.hostsHeader).foregroundStyle(.palette(.inkSecondary))
                }
                Section {
                    LabeledContent("Total", value: DataUsageFormat.bytes(detail?.thirtyDayTotal ?? 0))
                } header: {
                    Text("Last 30 Days").foregroundStyle(.palette(.inkSecondary))
                }
            }
            // 列底色要套在列的容器上(套在 List 上不會傳給列):深色的卡片才會比頁面亮(#392)。
            .listRow()
        }
        .appGroupedList()
        .monospacedDigit()
        .accessibilityIdentifier("dataUsage.hostDetail")
        .navigationTitle(row?.isDeleted == true ? String(localized: "Deleted Host") : (row?.name ?? ""))
        .hidesCollapsedTitle()
    }
}

// MARK: - 文字與顏色

enum DataUsageFormat {
    static func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .decimal)
    }
}

extension DataUsagePeriod {
    var title: LocalizedStringKey {
        switch self {
        case .today: "Today"
        case .week: "7 Days"
        case .month: "30 Days"
        }
    }

    var hostsHeader: LocalizedStringKey {
        switch self {
        case .today: "Hosts · Today"
        case .week: "Hosts · 7 Days"
        case .month: "Hosts · 30 Days"
        }
    }
}

extension DataUsageCategory {
    var title: LocalizedStringKey {
        switch self {
        case .total: "Total"
        case .network: "Wi-Fi & Cellular"
        case .direction: "Sent & Received"
        }
    }

    var legendKinds: [DataUsageSegment.Kind] {
        switch self {
        case .total: [.total]
        case .network: [.cellular, .wifi, .other]
        case .direction: [.received, .sent]
        }
    }
}

extension DataUsageSegment.Kind {
    var title: String {
        switch self {
        case .total: String(localized: "Total")
        case .cellular: String(localized: "Cellular")
        case .wifi: String(localized: "Wi-Fi")
        case .other: String(localized: "Other")
        case .sent: String(localized: "Sent")
        case .received: String(localized: "Received")
        }
    }

    var color: Color {
        switch self {
        case .total, .cellular, .received: .palette(.dataUsageCellular)
        case .wifi, .sent: .palette(.dataUsageWifi)
        case .other: .palette(.dataUsageOther)
        }
    }
}
