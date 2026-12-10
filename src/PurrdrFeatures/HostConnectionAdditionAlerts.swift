import PurrdrCore
import SwiftUI

/// 「加為連線方式」的詢問與身分驗證擋下的警告(ADR-0034、#1268)。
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
                Text(Self.message(for: pending))
            }
            .alert("This may not be the same host", isPresented: blockedPrompt, presenting: hosts.blockedMerge) { _ in
                Button("OK", role: .cancel) { hosts.dismissBlockedMerge() }
                    .accessibilityIdentifier("hosts.merge.blocked.ok")
            } message: { blocked in
                Text("“\(blocked.addedName)” didn’t match “\(blocked.keptName)”, so it was kept as a separate host.")
            }
    }

    private static func message(for pending: PendingHostMerge) -> LocalizedStringKey {
        if pending.identity == .unverifiable {
            return "“\(pending.addedName)” looks like the same host as “\(pending.keptName)”, but Purrdr can’t confirm it. Only add it if you’re sure it’s the same host. Both ways of connecting are kept."
        }
        return "“\(pending.addedName)” looks like the same host as “\(pending.keptName)”. Add it as another way to connect to “\(pending.keptName)”? Both ways of connecting are kept."
    }

    /// 有等使用者決定的加入時顯示;關閉提示(點外面)不代表決定,所以不清掉。
    private var mergePrompt: Binding<Bool> {
        Binding(get: { hosts.pendingMerge != nil }, set: { _ in })
    }

    private var blockedPrompt: Binding<Bool> {
        Binding(get: { hosts.blockedMerge != nil }, set: { if !$0 { hosts.dismissBlockedMerge() } })
    }
}

extension View {
    func hostConnectionAdditionAlerts(_ hosts: HostsModel) -> some View {
        modifier(HostConnectionAdditionAlerts(hosts: hosts))
    }
}
