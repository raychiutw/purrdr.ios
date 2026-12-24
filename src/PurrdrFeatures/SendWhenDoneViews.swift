import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 狀態 sheet 的「做完再送」開關(#305、#349:開關從輸入列移到狀態 sheet)。
/// 開著時送出的訊息排進主機的佇列、Agent 做完後依序送出。SSH 主機、舊版主機服務與唯讀裝置停用，原因寫在開關下方(`SendWhenDoneAvailability.unavailabilityReason`)。
struct SendWhenDoneToggle: View {
    @Bindable var model: SendWhenDoneModel
    var identifier = "status.sendWhenDone"

    var body: some View {
        Toggle(isOn: $model.isRequested) {
            Label("Send When Done", systemImage: "hourglass")
        }
        .disabled(model.availability != .available)
        .accessibilityIdentifier(identifier)
    }
}

extension SendWhenDoneAvailability {
    /// 停用的原因;可用時是 `nil`。寫在開關下方的說明(footer),不再點了才跳 alert(#626)。
    var unavailabilityReason: String? {
        switch self {
        case .available: nil
        case .needsHostService:
            HostServiceUpdateHint.sendWhenDone
        case .readOnlyDevice:
            String(localized: "This device is paired read-only, so it can’t queue messages.")
        }
    }
}

/// 對話最下面的 Send When Done 佇列(#305):分隔線「Sent in order when done」,暫停原因在泡泡上方，
/// 編號的虛線泡泡依送出順序;點泡泡可編輯(放回輸入框)、往前或往後移動一格調整順序、或刪除。
struct SendWhenDoneQueueView: View {
    let conversation: ConversationModel
    let model: SendWhenDoneModel

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            divider
            if let pause = model.pause {
                Label(pause.explanation, systemImage: "pause.circle")
                    .font(.caption)
                    .foregroundStyle(.palette(.inkSecondary))
                    .keepsIconColor()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("conversation.sendWhenDone.paused")
            }
            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                bubble(item, number: index + 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conversation.sendWhenDone")
    }

    private var divider: some View {
        HStack(spacing: 8) {
            Rectangle().fill(.palette(.separator)).frame(height: 1)
            Text("Sent in order when done")
                .font(.caption)
                .foregroundStyle(.palette(.inkSecondary))
                .fixedSize()
            Rectangle().fill(.palette(.separator)).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func bubble(_ item: SendWhenDoneItem, number: Int) -> some View {
        Menu {
            Button("Edit", systemImage: "pencil") { Task { await conversation.editSendWhenDone(item.id) } }
                .accessibilityIdentifier("conversation.sendWhenDone.edit")
            // 調整送出順序:往前或往後一格(VoiceOver 也從這裡操作)。
            if model.canMove(item.id, by: -1) {
                Button("Move Up", systemImage: "arrow.up") { Task { await model.move(item.id, by: -1) } }
                    .accessibilityIdentifier("conversation.sendWhenDone.moveUp")
            }
            if model.canMove(item.id, by: 1) {
                Button("Move Down", systemImage: "arrow.down") { Task { await model.move(item.id, by: 1) } }
                    .accessibilityIdentifier("conversation.sendWhenDone.moveDown")
            }
            Button("Delete", systemImage: "trash", role: .destructive) { Task { await model.remove(item.id) } }
                .accessibilityIdentifier("conversation.sendWhenDone.delete")
        } label: {
            PendingBubbleBody(text: item.text, number: number)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Queued message \(number): \(item.text)"))
        .accessibilityHint(Text("Opens options to edit, reorder, or delete."))
        .accessibilityIdentifier("conversation.sendWhenDone.item")
        .bubbleWidthLimit(.user)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private extension SendWhenDonePause {
    var explanation: LocalizedStringKey {
        switch self {
        case .sessionChanged: "Paused: this chat changed on the host. Edit or delete the first message to continue."
        case .unconfirmed: "Paused: the host couldn’t confirm the first message arrived. Check the chat, then edit or delete it to continue."
        case .other: "Paused by the host. Edit or delete the first message to continue."
        }
    }
}
