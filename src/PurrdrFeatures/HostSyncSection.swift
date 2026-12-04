import SwiftUI

/// 「主機同步」列(#30、#463、#853):帳號頁的開關與狀態,同步失敗時可再試一次。
/// 說明同步什麼、不同步什麼的文字放在 `HostSyncRows.footer`,由帳號頁的主機同步區當 footer。
struct HostSyncRows: View {
    static let footer: LocalizedStringKey =
        "Your hosts’ names, addresses, accounts, and icons sync to your other devices through your Purrdr member account. Passwords and keys never leave this device. Requires Purrdr Plus."

    let model: HostSyncModel
    /// UI 測試識別碼的前綴。
    var idPrefix = "account.hostSync"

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
            NavigationLink(value: SettingsRoute.plus) {
                Label("Host sync needs Purrdr Plus", systemImage: "arrow.triangle.2.circlepath")
            }
            .accessibilityIdentifier(idPrefix + ".plus")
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
