import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 所有主機用量頁(ADR-0023):同一個帳號只列一次,不同帳號各自列出、不加總;email 只在這支裝置上、預設縮寫。
/// 打開時讀一次,下拉每個帳號只查一台已連線的主機,連不上顯示上次的值。
struct CrossHostUsageView: View {
    @State private var model: CrossHostUsageModel
    let display: UsageDisplaySetting
    @State private var showsEmail = false

    init(model: @autoclosure () -> CrossHostUsageModel, display: UsageDisplaySetting) {
        _model = State(wrappedValue: model())
        self.display = display
    }

    var body: some View {
        List {
            displaySection
            if model.accounts.isEmpty {
                emptyState
            } else {
                ForEach(model.accounts) { account in
                    accountSection(account)
                }
                emailSection
            }
        }
        .appGroupedList()
        .navigationTitle("Usage on All Hosts")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .refreshable { await model.refresh() }
        .task { await model.load() }
        .accessibilityIdentifier("crossHostUsage")
    }

    // MARK: 內容

    /// 「用量顯示:已用／剩餘」(ADR-0028):全 app 唯一的入口,直接寫共用設定,主機首頁、聊天面板、頂列環與列表小環立即跟著變。
    private var displaySection: some View {
        Section {
            Picker("Usage Display", selection: Binding(get: { display.display }, set: { display.display = $0 })) {
                Text("Used").tag(PlanUsageModel.Display.used)
                Text("Remaining").tag(PlanUsageModel.Display.remaining)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("crossHostUsage.display")
        }
    }

    private var emptyState: some View {
        Section {
            if model.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("crossHostUsage.loading")
            } else {
                Text("No plan usage yet. Turn on usage reading from a host’s page in Settings, then pull down to check again.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("crossHostUsage.empty")
            }
        }
    }

    private func accountSection(_ account: AccountUsage) -> some View {
        let rows = cards(for: account)
        return Section {
            ForEach(rows) { card in
                UsageRingCard(content: card)
                    .accessibilityIdentifier(card.accessibilityIdentifier)
            }
        } header: {
            Text(verbatim: title(for: account))
                .foregroundStyle(.secondaryText)
        } footer: {
            footer(for: account)
        }
    }

    private func cards(for account: AccountUsage) -> [UsageRingCardContent] {
        let rows = PlanUsagePresentation.rows(
            for: account.usage, showing: display.display, now: .now, allGroups: true, showsReset: true)
        return rows.map {
            UsageRingCardContent(agentName: account.agent.planUsageName, agentKey: account.agent.planUsageKey, row: $0, display: display.display)
        }
    }

    private func title(for account: AccountUsage) -> String {
        let agentName = account.agent.planUsageName
        guard let email = account.account?.email, !email.isEmpty else { return agentName }
        let shown = showsEmail ? email : CrossHostUsage.maskedEmail(email)
        return "\(agentName) · \(shown)"
    }

    private func footer(for account: AccountUsage) -> some View {
        let names = model.hostNames(of: account).joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 4) {
            if !names.isEmpty {
                Text("On \(names)")
            }
            Text("Updated \(account.usage.capturedAt, format: .relative(presentation: .named))")
            if account.isLastKnown {
                Text("Couldn’t refresh just now. Showing the last result.")
            }
        }
        .foregroundStyle(.secondaryText)
    }

    private var emailSection: some View {
        Section {
            Toggle("Show Email Addresses", isOn: $showsEmail)
                .accessibilityIdentifier("crossHostUsage.showEmail")
        } footer: {
            Text("Email addresses stay on this device. The same account on several hosts is shown once.")
                .foregroundStyle(.secondaryText)
        }
    }
}
