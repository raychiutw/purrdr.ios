import PurrdrAgentFeatures
import PurrdrDesign
import SwiftUI

extension BotSetupPrompt.Kind {
    var title: String {
        switch self {
        case .install(let name): String(localized: "Install \(name) to Use Bots")
        case .connect(let name): String(localized: "Connect \(name) to Use Bots")
        case .updateHostService: String(localized: "Update the Host Service to Use Bots")
        case .pair: String(localized: "Set Up a Host to Use Bots")
        case .offline: String(localized: "Turn On a Host to Use Bots")
        }
    }

    var message: String {
        switch self {
        case .install, .connect, .updateHostService: String(localized: "Bots remember what you tell them and can work on a schedule.")
        case .pair: String(localized: "This device can’t open that host yet.")
        case .offline: String(localized: "Turn on the host and check that it’s online.")
        }
    }

    var button: String {
        switch self {
        case .install(let name): String(localized: "Install \(name)")
        case .connect(let name): String(localized: "Connect \(name)")
        case .updateHostService: String(localized: "Update Host Service")
        case .pair, .offline: String(localized: "Open Connection Settings")
        }
    }
}

extension BotSetupReason {
    var text: String {
        switch self {
        case .readOnly: String(localized: "This device can only view this host.")
        case .notInstalled(let name): String(localized: "\(name) isn’t installed on this host yet.")
        case .notConnected(let name): String(localized: "\(name) isn’t connected yet.")
        case .host(let reason): reason.text
        }
    }
}

/// Bot 分頁沒有主機能用 Bot(#1740):說明下一步;有好幾台時按鈕是選單,先選一台。
struct BotSetupEmptyState: View {
    let prompt: BotSetupPrompt
    let open: (BotSetupAction, HostSelection) -> Void

    private var actionable: [BotSetupPrompt.Row] { prompt.rows.filter { $0.action != nil } }

    var body: some View {
        ContentUnavailableView {
            Label(prompt.kind.title, systemImage: "person.crop.circle")
        } description: {
            VStack(spacing: 8) {
                Text(prompt.kind.message)
                if actionable.isEmpty {
                    Text("This device can only view. Do this from a device with full access.")
                        .accessibilityIdentifier("agentList.botSetup.readOnly")
                }
            }
        } actions: {
            if !actionable.isEmpty {
                actionControl
                    .primaryInlineButton()
                    .accessibilityIdentifier("agentList.botSetup.action")
            }
        }
        .emptyStateLabels()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agentList.botSetup")
        .scrollableEmptyState()
    }

    /// 只有一台就直接是按鈕;有好幾台是選單,先選一台,不能做的寫原因。
    @ViewBuilder
    private var actionControl: some View {
        if prompt.rows.count == 1, let row = actionable.first, let action = row.action {
            Button(prompt.kind.button) { open(action, row.id) }
        } else {
            Menu(prompt.kind.button) {
                ForEach(prompt.rows) { row in
                    Button {
                        if let action = row.action { open(action, row.id) }
                    } label: {
                        Text(verbatim: row.host.name)
                        if let reason = row.reason { Text(reason.text) }
                    }
                    .disabled(row.action == nil)
                }
            }
        }
    }
}
