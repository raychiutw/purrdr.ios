import PurrdrCore
import SwiftUI

/// 主機詳細頁的「中繼用量」列(purrdr.ios#1355):今天的估算與近 7 天概況,展開看 30 天明細;沒讀到的日子寫「No data」,不當成 0。
struct HostRelayUsageRow: View {
    let hostID: UUID
    let hosts: HostsModel
    @State private var summary: RelayUsageSummary?
    @State private var expanded = false
    @State private var statusReportedNoUsage = false

    var body: some View {
        if summary.map({ RelayUsageRowVisibility.isShown(summary: $0, statusReportedNoUsage: statusReportedNoUsage) }) ?? true {
            row
        }
    }

    private var row: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if let summary {
                if summary.isEmpty {
                    Text("Couldn’t read the relay usage yet. It shows up after this host connects and reports it.")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("hosts.relayUsage.unreadable")
                } else {
                    Text("Numbers are estimates from what this device read from the host.")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("hosts.relayUsage.caveat")
                    ForEach(summary.history) { day in
                        dayRow(day)
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Relay Usage")
                if let summary {
                    overview(summary)
                        .font(.footnote) // help:exempt 用量概況,非說明
                        .foregroundStyle(.secondaryText)
                        .accessibilityValue(summary.isEmpty ? Text(verbatim: "") : summary.dailyAverageLabel)
                }
            }
        }
        .accessibilityIdentifier("hosts.relayUsage")
        .task {
            summary = hosts.relayUsageSummary(for: hostID)
            statusReportedNoUsage = await hosts.recordRelayUsage(only: hostID)
            summary = hosts.relayUsageSummary(for: hostID)
        }
    }

    @ViewBuilder
    private func overview(_ summary: RelayUsageSummary) -> some View {
        if summary.isEmpty {
            Text("No usage read yet")
                .accessibilityIdentifier("hosts.relayUsage.summary")
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if let today = summary.todayEstimate {
                    Text("Today: about \(today.formatted()) messages")
                } else {
                    Text("Today: No data")
                }
                if let recent = summary.recentEstimate {
                    Text("Last 7 days: about \(recent.formatted()) messages on \(summary.recentDaysWithData.count) days with data")
                }
                RelayUsageBars(bars: summary.recentBars)
            }
            .accessibilityIdentifier("hosts.relayUsage.summary")
        }
    }

    private func dayRow(_ day: RelayUsageModel.DayUsage) -> some View {
        LabeledContent {
            if let usage = day.usage {
                Text("\(usage.messagesReceived.formatted()) received, \(usage.messagesSent.formatted()) sent")
            } else {
                Text("No data").foregroundStyle(.secondaryText)
            }
        } label: {
            Text(verbatim: day.date)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hosts.relayUsage.day.\(day.date)")
    }
}

private struct RelayUsageBars: View {
    let bars: [RelayUsageSummary.Bar]
    @ScaledMetric(relativeTo: .footnote) private var height = 28.0

    var body: some View {
        let peak = max(bars.compactMap(\.estimate).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(bars) { bar in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 2).fill(AccessibleColors.usageTrack)
                    if let estimate = bar.estimate {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(AccessibleColors.planUsageAmple.color)
                            .frame(height: max(3, height * CGFloat(estimate) / CGFloat(peak)))
                    }
                }
                .frame(width: 8, height: height)
            }
        }
        .padding(.top, 2)
        .accessibilityHidden(true)
        .accessibilityIdentifier("hosts.relayUsage.bars")
    }
}

private extension RelayUsageSummary {
    var dailyAverageLabel: Text {
        if let dailyAverage = recentDailyAverage {
            Text("Last 7 days: about \(dailyAverage.formatted()) messages a day")
        } else {
            Text(verbatim: "")
        }
    }
}
