import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 中繼服務頁的「今日中繼用量」(purrdr.ios#1332):每個中繼服務的估算加總與提醒,底下列各主機今日的收送訊息數與連線中的 app 數。
struct RelayUsageSection: View {
    let model: RelayUsageModel
    @State private var confirmsClear = false

    var body: some View {
        if !model.services.isEmpty || !model.hostRows.isEmpty {
            Section {
                ForEach(model.services) { service in
                    serviceRows(service)
                }
                ForEach(model.hostRows) { row in
                    hostRows(row)
                }
                Text("The estimate counts only the hosts this device knows about.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("account.relayUsage.caveat")
                Text("Daily numbers are what this device read from each host. Days without a reading show No data.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("account.relayUsage.historyCaveat")
                Button("Clear Usage History", role: .destructive) { confirmsClear = true }
                    .destructiveListAction()
                    .accessibilityIdentifier("account.relayUsage.clear")
                    .confirmationDialog("Clear usage history stored on this device?", isPresented: $confirmsClear, titleVisibility: .visible) {
                        Button("Clear Usage History", role: .destructive) { model.clearHistory() }
                    }
            } header: {
                Text("Relay Usage Today")
                    .foregroundStyle(.secondaryText)
            }
            .accessibilityIdentifier("account.relayUsage")
        }
    }

    @ViewBuilder
    private func serviceRows(_ service: RelayUsageModel.ServiceUsage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: URL(string: service.relayURL)?.host ?? service.relayURL)
                .font(.headline)
            Text("About \(service.estimatedMessages.formatted()) of about \(RelayFreeTier.dailyInboundMessages.formatted()) free messages today")
            ProgressView(value: min(service.fraction, 1))
            switch service.level {
            case .normal:
                EmptyView()
            case .warning:
                RelayWarningLabel { Text("Your relay has used \(Int(service.fraction * 100))% of Cloudflare’s free daily limit.") }
                    .accessibilityIdentifier("account.relayUsage.warning")
            case .exceeded:
                ErrorLabel(
                    String(localized: "Your relay has reached Cloudflare’s free daily limit. Connections may fail until it resets at 00:00 UTC."),
                    area: "RelayUsage", error: ErrorDescriptor(category: "relay_usage", code: "daily_limit_exceeded"))
                    .accessibilityIdentifier("account.relayUsage.exceeded")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account.relayUsage.service")
    }

    @ViewBuilder
    private func hostRows(_ row: RelayUsageModel.HostRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: row.usage.hostName)
                .font(.headline)
            LabeledContent("Messages received") { Text(row.usage.messagesReceived, format: .number) }
            LabeledContent("Messages sent") { Text(row.usage.messagesSent, format: .number) }
            LabeledContent("Apps connected") { Text(row.usage.connectedApps, format: .number) }
            if !row.history.isEmpty {
                RelayUsageHistoryRows(hostID: row.id, history: row.history)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account.relayUsage.host.\(row.id.uuidString)")
    }
}

/// 一台主機近 30 天的每日列表:預設列今天加近 7 天,展開看 30 天。沒有資料的日子寫「No data」,不當成 0。
private struct RelayUsageHistoryRows: View {
    let hostID: UUID
    let history: [RelayUsageModel.DayUsage]
    @State private var expanded = false

    private static let recentCount = 8

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(expanded ? history : Array(history.prefix(Self.recentCount))) { day in
                dayRow(day)
            }
        } label: {
            Text("Daily Usage")
        }
        .accessibilityIdentifier("account.relayUsage.history.\(hostID.uuidString)")
    }

    @ViewBuilder
    private func dayRow(_ day: RelayUsageModel.DayUsage) -> some View {
        if let usage = day.usage {
            LabeledContent {
                Text("\(usage.messagesReceived.formatted()) received, \(usage.messagesSent.formatted()) sent")
            } label: {
                Text(verbatim: day.date)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("account.relayUsage.day.\(day.date)")
        } else {
            LabeledContent {
                Text("No data").foregroundStyle(.secondaryText)
            } label: {
                Text(verbatim: day.date)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("account.relayUsage.day.\(day.date)")
        }
    }
}
