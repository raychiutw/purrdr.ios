import Charts
import PurrdrDesign
import SwiftUI

/// 每天一根的堆疊長條圖(流量頁與中繼用量共用):段與段之間留縫,點一根選那天,日期標在長條正下方。
struct DayBarChart<Kind: Hashable>: View {
    struct Segment {
        var kind: Kind
        var value: Int
    }

    struct Bar: Identifiable {
        /// 那天的識別(`yyyy-MM-dd`)。
        var id: String
        var date: Date
        /// 由下往上堆疊。
        var segments: [Segment]
        /// 那天沒有資料(不是 0):底部畫一小格中性色。
        var isMissing = false

        var total: Int { segments.reduce(0) { $0 + $1.value } }
    }

    /// 一種段的名稱(VoiceOver 念)與顏色。
    struct Series {
        var name: String
        var color: Color
    }

    let bars: [Bar]
    let selectedID: String?
    /// 圖表名稱,VoiceOver 用。
    let title: String
    let series: (Kind) -> Series
    let format: (Int) -> String
    /// 點的位置沒有長條時是 `nil`。
    let select: (String?) -> Void
    @State private var width: CGFloat = 0

    /// 要標籤的日期,取那天中午(長條的正中央)。右側 Y 軸標籤約佔 56pt,標籤寬約 44pt。
    private var labelDates: [Date] {
        let indices = DataUsageAxisLabels.labeledIndices(barCount: bars.count, plotWidth: Double(max(0, width - 56)), labelWidth: 44)
        return indices.compactMap { Calendar.current.date(byAdding: .hour, value: 12, to: bars[$0].date) }
    }

    /// 每個要標的日期,置中在那根長條下方。
    @ViewBuilder
    private func dayLabels(proxy: ChartProxy, geometry: GeometryProxy) -> some View {
        if let plot = proxy.plotFrame {
            let frame = geometry[plot]
            ForEach(labelDates, id: \.self) { date in
                if let x = proxy.position(forX: date) {
                    Text(date, format: .dateTime.month(.defaultDigits).day())
                        .font(.caption2).foregroundStyle(Color.palette(.inkSecondary))
                        .fixedSize()
                        .position(x: frame.minX + x, y: frame.maxY + 12)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private struct Mark: Identifiable {
        var id: String
        var bar: Bar
        var color: Color
        var start: Double
        var end: Double
    }

    private var marks: [Mark] {
        let peak = Double(max(bars.map(\.total).max() ?? 0, 1))
        let gap = peak * 0.012
        return bars.flatMap { bar -> [Mark] in
            if bar.isMissing { return [Mark(id: "\(bar.id)/missing", bar: bar, color: .palette(.separator), start: 0, end: peak * 0.02)] }
            var base = 0.0
            return bar.segments.enumerated().map { index, segment in
                let start = base + (index == 0 ? 0 : gap)
                let end = max(base + Double(segment.value), start)
                base += Double(segment.value)
                return Mark(id: "\(bar.id)/\(segment.kind)", bar: bar, color: series(segment.kind).color, start: start, end: end)
            }
        }
    }

    var body: some View {
        Chart {
            ForEach(marks) { mark in
                BarMark(
                    x: .value("Day", mark.bar.date, unit: .day), yStart: .value("From", mark.start), yEnd: .value("To", mark.end),
                    width: .ratio(0.7)
                )
                .foregroundStyle(mark.color)
                .cornerRadius(3)
                .opacity(selectedID == nil || selectedID == mark.bar.id ? 1 : 0.35)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(verbatim: format(Int(number))).font(.caption2).foregroundStyle(Color.palette(.inkSecondary))
                    }
                }
            }
        }
        // X 軸(#477):標籤自己畫在每根長條正下方(內建軸的刻度對不準長條、也會丟掉最後一個標籤);
        // 天數多放不下時整數倍略過、從今天往回數(`DataUsageAxisLabels`)。
        .chartXAxis(.hidden)
        .padding(.bottom, 20)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // 點一根長條:用點的位置換算成那天(不靠 chartXSelection,它在 iOS 要按住或拖曳)。
        .chartOverlay { proxy in
            GeometryReader { geometry in
                dayLabels(proxy: proxy, geometry: geometry)
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { location in
                        guard let plot = proxy.plotFrame else { return }
                        let x = location.x - geometry[plot].origin.x
                        guard let date: Date = proxy.value(atX: x) else { return }
                        select(bars.first { Calendar.current.isDate($0.date, inSameDayAs: date) }?.id)
                    }
            }
        }
        // VoiceOver:每根念日期與各段的量。
        .accessibilityChartDescriptor(DayBarChartDescriptor(bars: bars, title: title, series: series, format: format))
    }
}

/// 圖表的 VoiceOver 描述:X 軸是日期,每一種段一條數列;沒有資料的日子沒有數值。
private struct DayBarChartDescriptor<Kind: Hashable>: AXChartDescriptorRepresentable {
    let bars: [DayBarChart<Kind>.Bar]
    let title: String
    let series: (Kind) -> DayBarChart<Kind>.Series
    let format: (Int) -> String

    func makeChartDescriptor() -> AXChartDescriptor {
        let labels = bars.map { $0.date.formatted(.dateTime.month().day()) }
        let peak = max(Double(bars.map(\.total).max() ?? 0), 1)
        let format = format
        let xAxis = AXCategoricalDataAxisDescriptor(title: String(localized: "Day"), categoryOrder: labels)
        let yAxis = AXNumericDataAxisDescriptor(title: title, range: 0...peak, gridlinePositions: []) { format(Int($0)) }
        var kinds: [Kind] = []
        for kind in bars.flatMap({ $0.segments.map(\.kind) }) where !kinds.contains(kind) { kinds.append(kind) }
        let data = kinds.map { kind in
            AXDataSeriesDescriptor(
                name: series(kind).name, isContinuous: false,
                dataPoints: bars.enumerated().map { index, bar in
                    AXDataPoint(x: labels[index], y: bar.isMissing ? nil : Double(bar.segments.first { $0.kind == kind }?.value ?? 0))
                })
        }
        return AXChartDescriptor(
            title: title, summary: nil, xAxis: xAxis, yAxis: yAxis, additionalAxes: [],
            series: data.isEmpty ? [AXDataSeriesDescriptor(name: String(localized: "Total"), isContinuous: false, dataPoints: [])] : data)
    }
}

/// 圖例的一項:色塊加名稱,可再帶數字。
struct ChartLegendItem: View {
    let name: String
    let color: Color
    var value: String?

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(verbatim: name).font(.caption).foregroundStyle(.palette(.inkSecondary))
            if let value { Text(verbatim: value).font(.caption.weight(.semibold)).monospacedDigit() }
        }
    }
}
