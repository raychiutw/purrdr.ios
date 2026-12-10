import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// Agent 展開裡「用量讀取」的列(#1265、ADR-0023 補遺):讀用量的開關全 app 只放這裡。
/// 需要同意才能讀的 Agent(Antigravity)是開關;同意用統一的「寫入主機設定」sheet(掛在 Agent 頁整頁)。
/// Claude、Codex 走 API,不用改主機設定,只說明一句。
struct AgentUsageReadingRows: View {
    let agent: AgentID
    let kind: AgentExpansionPlan.UsageReading
    let isDisabled: Bool
    /// 用量讀取的 model(只有 `.toggle` 用得到;同意與還原的狀態機在它上面)。
    let model: PlanUsageModel?

    private var key: String { agent.canonicalName }

    var body: some View {
        switch kind {
        case .none:
            EmptyView()
        case .alwaysOn:
            Text("Plan usage is read automatically. Nothing to set up.")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hosts.agents.\(key).usage.automatic")
        case .toggle:
            if let model { toggleRows(model) }
        }
    }

    @ViewBuilder
    private func toggleRows(_ model: PlanUsageModel) -> some View {
        Toggle(isOn: Binding(get: { isOn(model) }, set: { on in change(model, to: on) })) {
            HStack {
                Text("Usage Reading")
                if isBusy(model) {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(isDisabled || !canChange(model))
        .accessibilityIdentifier("hosts.agents.\(key).usage.toggle")
        // 只在這一列顯示(Agent 啟用且展開)時才查用量,離開就停;進頁面不會替沒展開的 Agent 查。
        .onAppear { model.appeared() }
        .onDisappear { model.disappeared() }
        if let message = model.message {
            ErrorLabel(message.text, area: "AgentUsageReading", error: message.descriptor)
                .font(.footnote) // help:exempt 錯誤訊息,非說明
                .accessibilityIdentifier("hosts.agents.\(key).usage.message")
        }
    }

    private func change(_ model: PlanUsageModel, to on: Bool) {
        Task { on ? await model.requestConsent() : await model.turnOff() }
    }

    private func isOn(_ model: PlanUsageModel) -> Bool {
        if case .installing = model.state { return true }
        return model.canTurnOff
    }

    private func isBusy(_ model: PlanUsageModel) -> Bool {
        switch model.state {
        case .checking, .installing, .turningOff: true
        default: false
        }
    }

    private func canChange(_ model: PlanUsageModel) -> Bool {
        switch model.state {
        case .needsConsent, .loading, .loaded, .noData, .failed: true
        case .confirming, .checking, .installing, .turningOff, .unsupportedConnection, .noAgentEnabled: false
        }
    }
}
