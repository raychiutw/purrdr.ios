import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 編輯已存主機時選了「中繼模式」(#1045):一段白話說明、一個主要按鈕、進度,完成後回到主機頁。
/// 文字一步一句,不寫技術名詞;狀態與文案在 `RelayActivationModel`。
struct RelayActivationSection: View {
    @Bindable var model: RelayActivationModel
    /// 主機名稱欄目前的內容(空白用原本的名稱)。
    let name: String
    /// 啟用完成、已存下:交給編輯頁的儲存後動作(回到主機頁)。
    let onActivated: (HostConfiguration) -> Void

    var body: some View {
        Section {
            switch model.availability {
            case .canActivate:
                canActivateContent
            case .needsRelayPairing:
                Text("This host isn’t paired with this device yet. Add it again with Relay Mode: tap + in Hosts, then choose Relay Mode.")
                    .accessibilityIdentifier("hostEditor.relay.needsPairing")
            }
        } footer: {
            Text("Company devices may flag a long encrypted connection to another country. Ask your IT team first.")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hostEditor.relayMonitoringWarning")
        }
        .task { await model.prepare() }
        .onChange(of: model.phase) { _, phase in
            if phase == .done, let host = model.activatedHost { onActivated(host) }
        }
    }

    @ViewBuilder
    private var canActivateContent: some View {
        Text("Purrdr will connect to this host through its relay, with no Tailscale needed. Login Shell and Files won’t be available.")
        switch model.phase {
        case .explaining:
            EmptyView()
        case .working:
            HStack(spacing: 12) {
                ProgressView()
                Text("Turning on Relay Mode…")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hostEditor.relay.working")
        case .done:
            Label("Relay Mode is on", systemImage: "checkmark.circle.fill")
                .accessibilityIdentifier("hostEditor.relay.done")
        case .problem(let problem):
            VStack(alignment: .leading, spacing: 6) {
                ErrorLabel(problem.headline, area: "RelayActivation", error: ErrorDescriptor(category: "relay_activation", code: problem.recordCode))
                    .font(.headline)
                ForEach(Array(problem.steps.enumerated()), id: \.offset) { _, step in
                    Text(verbatim: step)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hostEditor.relay.problem")
        }
        Button {
            Task { await model.activate(name: name) }
        } label: {
            Text("Turn On Relay Mode")
        }
        .listAction()
        .disabled(!model.canActivate)
        .accessibilityIdentifier("hostEditor.relay.activate")
    }
}
