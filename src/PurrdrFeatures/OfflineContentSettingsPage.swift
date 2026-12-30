import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 設定 > 離線內容(#1724):用量、清除、開關。
struct OfflineContentSettingsPage: View {
    let model: OfflineContentModel

    var body: some View {
        List {
            Group {
                Section {
                    Toggle(
                        "Keep Offline Content",
                        isOn: Binding(get: { model.isEnabled }, set: { model.setEnabled($0) }))
                        .accessibilityIdentifier("settings.offline.toggle")
                        // confirmationDialog:anchor 觸發的是這個開關;確認的按鈕同步呼叫(#1002)。
                        .confirmationDialog(
                            "Turn Off Offline Content?", isPresented: presents(.disable), titleVisibility: .visible
                        ) {
                            Button("Turn Off and Delete", role: .destructive) { model.acceptConfirmation(.disable) }
                        } message: {
                            Text("Saved conversations are deleted from this device. Messages that haven’t been sent are kept.")
                        }
                } footer: { // help:exempt 隱私揭露:內容存在哪裡、有沒有另外加密、何時刪除
                    Text("Conversations you’ve read are kept only on this device so you can read them offline. They aren’t separately encrypted, and they’re deleted when you remove the host. If you turn this off, what you read is still there until you quit the app.")
                        .foregroundStyle(.palette(.inkSecondary))
                }
                Section {
                    LabeledContent("Space Used") { usageValue { $0.bytes.formatted(.byteCount(style: .file)) } }
                        .accessibilityIdentifier("settings.offline.bytes")
                    LabeledContent("Chats") { usageValue { $0.chats.formatted() } }
                        .accessibilityIdentifier("settings.offline.chats")
                    if model.deletionFailed {
                        ErrorLabel(
                            String(localized: "Couldn’t delete everything. Some offline content is still on this device."),
                            area: "Settings", error: ErrorDescriptor(category: "Settings", code: "offlineContent.delete"))
                            .accessibilityIdentifier("settings.offline.error")
                    }
                    Button("Clear Offline Content", systemImage: "trash", role: .destructive) { model.requestClear() }
                        .destructiveListAction()
                        .accessibilityIdentifier("settings.offline.clear")
                        .confirmationDialog(
                            "Clear Offline Content?", isPresented: presents(.clear), titleVisibility: .visible
                        ) {
                            Button("Clear", role: .destructive) { model.acceptConfirmation(.clear) }
                        } message: {
                            Text("Messages that haven’t been sent are kept.")
                        }
                }
            }
            .listRow()
        }
        .appGroupedList()
        .navigationTitle("Offline Content")
        .hidesCollapsedTitle()
        .task { await model.load() }
    }

    private func presents(_ confirmation: OfflineContentModel.Confirmation) -> Binding<Bool> {
        Binding(
            get: { model.confirmation == confirmation },
            set: { if !$0, model.confirmation == confirmation { model.confirmation = nil } })
    }

    @ViewBuilder private func usageValue(_ text: (ConversationCacheUsage) -> String) -> some View {
        if let usage = model.usage {
            Text(verbatim: text(usage))
        } else if model.isUsageUnreadable {
            Text("Unavailable")
        } else {
            SkeletonBlock(width: 64).skeleton(identifier: "offlineContent.loading")
        }
    }
}
