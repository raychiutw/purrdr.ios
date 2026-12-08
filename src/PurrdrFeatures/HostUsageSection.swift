import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機首頁「用量」區下拉重新整理的接點(#743):整頁的 `.refreshable` 呼叫它,轉給區塊裡的 model。
@MainActor
final class UsageRefreshHandle {
    var action: (() async -> Void)?

    func refresh() async {
        await action?()
    }
}

/// 主機首頁的用量區(#743):每個用量週期一張圓環卡(`UsageRingCard`),沒有單獨的用量頁。
/// 這台主機有多個 Agent 時,最上面是 Agent 選擇(勾選列);下拉整頁重新查詢,說明查詢方式(需要傳輸、不耗 token)。
/// 開啟用量顯示(Claude、Antigravity 要先同意修改主機設定)就地完成:同意後留在主機頁、圓環卡原地出現。
/// 讀取中、需要開啟、讀不到都是區塊內的白話說明,區塊不無聲消失。
struct HostUsageSection: View {
    @State private var model: PlanUsageModel
    let refresh: UsageRefreshHandle
    @Environment(\.scenePhase) private var scenePhase

    init(model: @autoclosure () -> PlanUsageModel, refresh: UsageRefreshHandle) {
        _model = State(wrappedValue: model())
        self.refresh = refresh
    }

    private var copy: PlanUsageCopy { model.agent.planUsageCopy }

    private var hostName: String {
        model.hosts.first { $0.id == model.host }?.name ?? ""
    }

    var body: some View {
        // 這台主機沒有啟用任何有用量的 Agent(#477):不查也不顯示整區。
        if !model.agents.isEmpty {
            Section {
                if model.showsAgentPicker {
                    Picker("Agent", selection: agentSelection) {
                        ForEach(model.agents, id: \.self) { agent in
                            Text(verbatim: agent.planUsageName).tag(agent)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("usage.agent")
                }
                content
                    .alert(copy.consentAlertTitle, isPresented: confirming) {
                        Button("Change Settings") { Task { await model.confirm() } }
                        Button("Cancel", role: .cancel) { model.cancelConsent() }
                    } message: {
                        Text(consentMessage)
                    }
                if let message = model.message {
                    ErrorLabel(message.text, area: "HostUsage", error: message.descriptor)
                        .font(.footnote)
                        .accessibilityIdentifier("usage.message")
                }
                if model.canTurnOff { options }
            } header: {
                // 查詢的生命週期掛在標題上:區塊在畫面上才查,離開或進背景就停(Section 本身沒有單一的出現與消失)。
                HStack {
                    Text("Plan Usage")
                        .foregroundStyle(.secondaryText)
                        .task(id: scenePhase == .active) {
                            refresh.action = { [model] in await model.refresh() }
                            if scenePhase == .active { model.appeared() } else { model.disappeared() }
                        }
                        .onDisappear { model.disappeared() }
                    Spacer()
                    HelpInfoButton(topic: .usageDisplay)
                }
            } footer: {
                footer
            }
        }
    }

    // MARK: 內容

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            progress("Checking \(hostName)…")
                .skeleton(identifier: "usage.loading", announces: true)
        case .loaded:
            if model.cards.isEmpty {
                noData
            } else {
                ForEach(model.cards) { card in
                    UsageRingCard(content: card)
                        .accessibilityIdentifier(card.accessibilityIdentifier)
                }
            }
        case .noData:
            noData
        case .noAgentEnabled:
            EmptyView()
        case .needsConsent, .confirming:
            VStack(alignment: .leading, spacing: 8) {
                Text("To see \(copy.shortName)’s plan usage, turn on usage display for \(hostName).")
                    .foregroundStyle(.secondaryText)
                Button {
                    Task { await model.requestConsent() }
                } label: {
                    Text("Turn On Usage Display")
                        .fontWeight(.semibold)
                        .frame(minHeight: 44)
                }
                .listAction()
                .accessibilityIdentifier("usage.enable.\(model.agent.planUsageKey)")
            }
            .padding(.vertical, 4)
        case .checking:
            progress("Checking the host…")
        case .installing:
            progress(copy.installingTitle)
        case .turningOff:
            progress(copy.restoringTitle)
        case .unsupportedConnection:
            Text("Plan usage needs host service \(HostServiceRequirement.minimumVersion.description) or later. Update the host service on the host.")
                .foregroundStyle(.secondaryText)
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityIdentifier("usage.unsupported")
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 8) {
                ErrorLabel(failure.text, area: "HostUsage", error: failure.descriptor)
                // 要使用者在主機上執行的指令一律有拷貝鈕(#359)。
                if failure == .codexNotSignedIn {
                    InstructionView(instruction: AddHostGuideInstruction(text: String(localized: "Run this on the host:"), command: "codex login"))
                }
                Button {
                    Task { await model.refresh() }
                } label: {
                    Text("Try Again").frame(minHeight: 44)
                }
                .listAction()
                .accessibilityIdentifier("usage.retry")
            }
            .padding(.vertical, 4)
            .accessibilityIdentifier("usage.failed.\(model.agent.planUsageKey)")
        }
    }

    private var noData: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(copy.noDataTitle).font(.headline)
            Text(copy.noDataDetail(hostName)).foregroundStyle(.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("usage.noData.\(model.agent.planUsageKey)")
    }

    /// 局部動作進行中(查詢、安裝、還原):小轉圈加說明。
    private func progress(_ title: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(title)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    // MARK: 進階(關閉、更新腳本)

    /// 低頻動作收在展開列裡(#742:不開第 3 階):更新舊的用量腳本、關閉用量顯示並還原主機設定。
    private var options: some View {
        DisclosureGroup {
            if model.wrapperUpdateAvailable {
                Button("Update Claude Usage Script", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await model.requestWrapperUpdate() }
                }
                .listAction()
                .accessibilityIdentifier("usage.updateWrapper")
            }
            Button(copy.turnOffTitle, systemImage: "arrow.uturn.backward") {
                Task { await model.turnOff() }
            }
            .destructiveListAction()
            .accessibilityIdentifier("usage.turnOff")
        } label: {
            Text("Usage Options")
                .accessibilityIdentifier("usage.options")
        }
    }

    // MARK: 說明

    /// 查詢方式(DESIGN.md)與來源說明。
    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let cost = model.cost {
                Group {
                    if cost.refreshesAutomatically {
                        Label("Uses no tokens or data · Refreshes automatically while open", systemImage: "arrow.clockwise")
                    } else {
                        Label("Uses data, not tokens · Pull down to check again", systemImage: "hand.draw")
                    }
                }
            }
            if case .loaded(let usage) = model.state, !model.cards.isEmpty {
                copy.footnote(PlanUsagePresentation.asOf(usage, now: .now))
            }
        }
        .foregroundStyle(.secondaryText)
    }

    private var agentSelection: Binding<AgentID> {
        Binding { model.agent } set: { model.select(agent: $0) }
    }

    private var confirming: Binding<Bool> {
        Binding {
            if case .confirming = model.state { return true }
            return false
        } set: { _ in
            // alert 關閉時 SwiftUI 會先設 false 再執行按鈕;狀態交給按鈕處理，否則「確認」會先被當成取消。
        }
    }

    private var consentMessage: String {
        guard case .confirming(let user) = model.state else { return "" }
        return copy.consentMessage(user)
    }
}

extension UsageRingCardContent {
    /// UI 測試與無障礙識別:`usage.card.<Agent>.<週期>`,有模型群組(Antigravity)時多一段群組。
    var accessibilityIdentifier: String {
        let agent = row.group == .general ? "" : ".\(row.group.accessibilityKey)"
        return "usage.card.\(agentKey)\(agent).\(row.period.accessibilityKey)"
    }
}
