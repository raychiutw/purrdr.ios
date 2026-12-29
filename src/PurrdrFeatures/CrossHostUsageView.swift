import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 所有主機用量頁(ADR-0023):同一個帳號只列一次,不同帳號各自列出、不加總;email 只在這支裝置上、預設縮寫。
/// 打開時讀一次,下拉每個帳號只查一台已連線的主機,連不上顯示上次的值。
struct CrossHostUsageView: View {
    @State private var model: CrossHostUsageModel
    let display: UsageDisplaySetting
    /// 空狀態的下一步(#1267):到哪台主機的 Agent 頁開啟用量讀取,或先新增主機。
    let guide: UsageSetupGuide.Guide
    @State private var showsEmail = false

    init(model: @autoclosure () -> CrossHostUsageModel, display: UsageDisplaySetting, guide: UsageSetupGuide.Guide) {
        _model = State(wrappedValue: model())
        self.display = display
        self.guide = guide
    }

    var body: some View {
        List {
            Group {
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
            .listRow()
        }
        .appGroupedList()
        .navigationTitle("Usage")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .pullToReload { await model.refresh() }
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
            .pickerStyle(.inline)
            .accessibilityIdentifier("crossHostUsage.display")
        } header: {
            HStack {
                Spacer()
                HelpInfoButton(topic: .usageReading)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        Section {
            if model.isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("crossHostUsage.loading")
            } else {
                Text(guide.message.text)
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("crossHostUsage.empty")
            }
        }
        if !model.isLoading {
            Section {
                ForEach(guide.steps, id: \.route) { step in
                    NavigationLink(value: step.route) {
                        step.title
                    }
                    .accessibilityIdentifier(step.identifier)
                }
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
                .foregroundStyle(.palette(.inkSecondary))
        } footer: { // help:exempt 資料狀態(更新時間、主機),非說明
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
        .foregroundStyle(.palette(.inkSecondary))
    }

    private var emailSection: some View {
        Section {
            Toggle("Show Email Addresses", isOn: $showsEmail)
                .accessibilityIdentifier("crossHostUsage.showEmail")
        }
    }
}

extension UsageSetupGuide.Message {
    /// 空狀態上方的一句說明(只有這一句,下面的入口不再重複)。
    var text: LocalizedStringKey {
        switch self {
        case .turnOn: "No plan usage yet. Choose a host below to turn on usage reading."
        case .automatic: "No plan usage yet. Claude Code and Codex are read automatically once a host is connected."
        }
    }
}

extension UsageSetupGuide.Step {
    /// 空狀態的一鍵入口文字(白話動作,不寫技術名詞)。
    var title: Text {
        switch self {
        case .addHost: Text("Add a Host")
        case .hostAgents(_, let name): Text(verbatim: name)
        }
    }

    var identifier: String {
        switch self {
        case .addHost: "crossHostUsage.addHost"
        case .hostAgents(let id, _): "crossHostUsage.setup.\(id.uuidString)"
        }
    }
}

extension UsageRingCardContent {
    /// UI 測試與無障礙識別:`usage.card.<Agent>.<週期>`,有模型群組(Antigravity)時多一段群組。
    var accessibilityIdentifier: String {
        let agent = row.group == .general ? "" : ".\(row.group.accessibilityKey)"
        return "usage.card.\(agentKey)\(agent).\(row.period.accessibilityKey)"
    }
}
