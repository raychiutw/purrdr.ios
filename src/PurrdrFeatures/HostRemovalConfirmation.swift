import SwiftUI

struct HostRemovalConfirmation: ViewModifier {
    @Binding var request: HostDeletionRequest?
    let hosts: HostsModel
    let isLastConnection: Bool
    let confirm: (HostDeletionRequest, Bool) -> Void

    func body(content: Content) -> some View {
        // confirmationDialog:anchor 由呼叫端的按鈕、左滑或長按選單觸發
        content.confirmationDialog(
            Text("Remove “\(request?.name ?? "")” from This Device?"),
            isPresented: Binding { request != nil } set: { if !$0 { request = nil } },
            titleVisibility: .visible, presenting: request
        ) { request in
            Button("Remove Host", systemImage: "trash", role: .destructive) { confirm(request, false) }
                .accessibilityIdentifier("hosts.delete.confirm")
            // 系統確認對話框放不進勾選框:兩顆按鈕,預設(第一顆)不動主機(#885)。
            if hosts.offersHostServiceRemoval(for: request.id) {
                Button("Remove Host and Host Service", role: .destructive) { confirm(request, true) }
                    .accessibilityIdentifier("hosts.delete.confirmWithService")
            }
            Button("Cancel", role: .cancel) { self.request = nil }
        } message: { request in
            Text(verbatim: message(request))
        }
    }

    private func message(_ request: HostDeletionRequest) -> String {
        // 連不上主機時主機服務會留著:刪除前先說明,刪除後頁面已離開、提示看不到(#885)。
        let removal = hosts.offersHostServiceRemoval(for: request.id)
            ? String(localized: "This only removes the host from Purrdr. The host itself and the agents on it aren’t affected. Anything Purrdr added for this device on the host is put back.\nChoose “Remove Host and Host Service” to also remove the host service from the host. If the host can’t be reached, the host service stays on it.")
            : String(localized: "This only removes the host from Purrdr. The host itself and the agents on it aren’t affected. Anything Purrdr added for this device on the host is put back.")
        guard isLastConnection else { return removal }
        return String(localized: "This is the only way to connect to this host, so the host will be removed too.") + "\n" + removal
    }
}

extension View {
    func hostRemovalConfirmation(
        request: Binding<HostDeletionRequest?>, hosts: HostsModel, isLastConnection: Bool = false,
        confirm: @escaping (HostDeletionRequest, Bool) -> Void
    ) -> some View {
        modifier(HostRemovalConfirmation(request: request, hosts: hosts, isLastConnection: isLastConnection, confirm: confirm))
    }
}
