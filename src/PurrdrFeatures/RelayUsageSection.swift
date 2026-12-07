import PurrdrCore
import SwiftUI

/// 帳號頁的「中繼模式」用量區(#981):今日訊息數與歸零時間,以及每台主機目前連線的裝置數。
/// 只有已開通的會員會畫出這一區(呼叫端判斷)。快用完與用完用警示色加文字說明,不只靠顏色。
struct RelayUsageSection: View {
    let model: RelayUsageModel

    var body: some View {
        Section {
            if let usage = model.usage {
                RelayUsageSummaryRow(usage: usage)
                ForEach(Array(usage.hosts.enumerated()), id: \.offset) { _, host in
                    RelayHostUsageRow(host: host)
                }
            }
            if model.loadFailed {
                ErrorLabel(
                    String(localized: "Couldn’t update Relay Mode usage. Pull down to try again."), area: "RelayUsage",
                    error: ErrorDescriptor(category: "RelayUsage", code: "loadFailed"))
                    .accessibilityIdentifier("account.relayUsage.problem")
            }
        } header: {
            Text("Relay Mode")
                .foregroundStyle(.secondaryText)
        }
        .accessibilityIdentifier("account.relayUsage")
    }
}

private extension RelayUsageLevel {
    var tint: Color { self == .normal ? Color.primary : Color.orange }
}

private struct RelayUsageSummaryRow: View {
    let usage: RelayDailyUsage

    var body: some View {
        let text = RelayUsageText(usage)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: text.summary)
                    .foregroundStyle(usage.level.tint)
                    .accessibilityIdentifier("account.relayUsage.summary")
                Spacer()
                Text(verbatim: text.resetNote)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("account.relayUsage.reset")
            }
            if let hint = text.hint {
                Text(verbatim: hint)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("account.relayUsage.hint")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RelayHostUsageRow: View {
    let host: RelayHostUsage

    var body: some View {
        let text = RelayHostUsageText(host)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: text.title)
                Spacer()
                Text(verbatim: text.devices)
                    .foregroundStyle(host.level.tint)
            }
            if let hint = text.hint {
                Text(verbatim: hint)
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("account.relayUsage.host")
    }
}
