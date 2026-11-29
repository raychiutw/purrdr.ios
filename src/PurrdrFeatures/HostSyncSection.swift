import SwiftUI

/// 「主機同步」列(#30、#463;帳號頁「Plus 功能」區與主機首頁共用,#742):開關與狀態、沒有 Purrdr Plus 時的訂閱入口。
/// 說明同步什麼、不同步什麼的文字放在 `HostSyncRows.footer`,由「Plus 功能」區當 footer。
struct HostSyncRows: View {
    static let footer: LocalizedStringKey =
        "Your hosts’ names, addresses, accounts, and icons sync to your other devices through your Purrdr member account. Passwords and keys never leave this device. Requires Purrdr Plus."

    let model: HostSyncModel
    let plus: SubscriptionModel?
    let member: MemberModel
    /// UI 測試識別碼的前綴:帳號頁是 `settings.hostSync`,主機首頁(#742)是 `hosts.sync`,兩邊同時在畫面階層裡時不撞名。
    var idPrefix = "settings.hostSync"

    var body: some View {
        Toggle("Sync Hosts", isOn: Binding(get: { model.isEnabled }, set: { enabled in Task { await model.setEnabled(enabled) } }))
            .accessibilityIdentifier(idPrefix)
        statusRow
    }

    @ViewBuilder
    private var statusRow: some View {
        switch model.status {
        case .off:
            EmptyView()
        case .syncing:
            LabeledContent("Status") { Text("Syncing…") }
                .accessibilityIdentifier(idPrefix + ".status")
        case .upToDate(let date):
            LabeledContent("Last Synced") { Text(date, style: .relative) }
                .accessibilityIdentifier(idPrefix + ".status")
        case .needsPlus:
            if let plus {
                NavigationLink {
                    PlusView(model: plus, member: member)
                } label: {
                    Label("Host sync needs Purrdr Plus", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityIdentifier(idPrefix + ".plus")
            } else {
                Text("Host sync needs Purrdr Plus")
                    .accessibilityIdentifier(idPrefix + ".plus")
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: message)
                    .foregroundStyle(.secondaryText)
                Button("Try Again") { Task { await model.sync() } }
                    .listAction()
                    .accessibilityIdentifier(idPrefix + ".retry")
            }
            .accessibilityIdentifier(idPrefix + ".problem")
        }
    }
}
