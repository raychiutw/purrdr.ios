import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 「加為連線方式」的詢問(ADR-0034、#1268)。
/// 獨立成 modifier:接在 `TopNavigationView` 的長鏈上會讓型別檢查逾時。
private struct HostConnectionAdditionAlerts: ViewModifier {
    let hosts: HostsModel

    func body(content: Content) -> some View {
        content
            .alert("Add as another connection?", isPresented: mergePrompt, presenting: hosts.pendingMerge) { _ in
                Button("Add Connection") { Task { try? await hosts.confirmPendingMerge() } }
                    .accessibilityIdentifier("hosts.merge.confirm")
                Button("Keep Separate", role: .cancel) { try? hosts.declinePendingMerge() }
                    .accessibilityIdentifier("hosts.merge.decline")
            } message: { pending in
                Text(verbatim: Self.message(for: pending, error: hosts.mergeError))
            }
            .reportsErrorDisplay(hosts.mergeError, area: "hosts.merge")
    }

    private static func message(for pending: PendingHostMerge, error: DisplayedError?) -> String {
        let base = message(for: pending)
        guard let error else { return base }
        return base + "\n\n" + error.text
    }

    private static func message(for pending: PendingHostMerge) -> String {
        return String(localized: "“\(pending.addedName)” looks like the same host as “\(pending.keptName)”. Add it as another way to connect to “\(pending.keptName)”? Both ways of connecting are kept.")
    }

    /// 有等使用者決定的加入時顯示;關閉提示(點外面)不代表決定,所以不清掉。
    private var mergePrompt: Binding<Bool> {
        Binding(get: { hosts.pendingMerge != nil }, set: { _ in })
    }
}

extension View {
    func hostConnectionAdditionAlerts(_ hosts: HostsModel) -> some View {
        modifier(HostConnectionAdditionAlerts(hosts: hosts))
    }
}
