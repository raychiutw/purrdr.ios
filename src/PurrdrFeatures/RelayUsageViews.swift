import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 中繼服務頁的「今日中繼用量」(purrdr.ios#1332):每個中繼服務的估算加總與提醒,底下列各主機今日的收送訊息數與連線中的 app 數。
struct RelayUsageSection: View {
    let model: RelayUsageModel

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
                Label {
                    Text("Your relay has used \(Int(service.fraction * 100))% of Cloudflare’s free daily limit.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(AccessibleColors.planUsageLow.color)
                }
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
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account.relayUsage.host.\(row.id.uuidString)")
    }
}
