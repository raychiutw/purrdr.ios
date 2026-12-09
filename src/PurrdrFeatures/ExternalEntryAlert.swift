import SwiftUI

extension View {
    /// 新增主機引導進行中收到外部連結(F10、#1163):問是否放棄目前引導。
    /// 由外部連結觸發、沒有可錨定的按鈕,而且要使用者決定才能繼續,所以用 alert(見 `AlertUsageTests` 的登記)。
    /// 按鈕一律同步呼叫 `SettingsFlow` 的動作(不包 Task,#1002)。
    func externalEntryAlert(flow: SettingsFlow) -> some View {
        alert(
            "Discard the Host You’re Adding?",
            isPresented: Binding(
                get: { flow.pendingExternalEntry != nil },
                set: { if !$0 { flow.keepGuideAgainstExternalEntry() } })
        ) {
            Button("Discard and Add That Host", role: .destructive) { flow.acceptExternalEntry() }
            Button("Keep Adding", role: .cancel) { flow.keepGuideAgainstExternalEntry() }
        } message: {
            Text("Someone sent a link to add a host. Adding that host will lose what you’ve entered. If you keep adding, the link won’t be kept. Tap it again when you need it.")
        }
    }
}
