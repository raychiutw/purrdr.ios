import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 編輯已存主機時選了「中繼模式」(#1045):一段白話說明、一個主要按鈕、進度,完成後停在原頁、按「Done」才回到主機頁(#1198)。
/// 文字一步一句,不寫技術名詞;狀態與文案在 `RelayActivationModel`。
struct RelayActivationSection: View {
    @Bindable var model: RelayActivationModel
    /// 主機名稱欄目前的內容(空白用原本的名稱)。
    let name: String
    /// 使用者按「Done」:交給編輯頁的儲存後動作(回到主機頁)。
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
        } header: {
            HStack {
                Spacer()
                HelpInfoButton(topic: .relayMonitoring)
            }
        }
        .task { await model.prepare() }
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
            VStack(alignment: .leading, spacing: 6) {
                Label("Relay Mode is on", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                Text("This host now connects through Relay Mode.")
                Text("It’s saved. To change the name, tap Done, then open Name on the host page.")
            }
            .accessibilityElement(children: .combine)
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
        if model.phase == .done {
            Button {
                if let host = model.finish() { onActivated(host) }
            } label: {
                Text("Done")
            }
            .listAction()
            .accessibilityIdentifier("hostEditor.relay.finish")
        } else {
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
}
