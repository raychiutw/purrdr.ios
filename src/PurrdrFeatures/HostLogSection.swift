import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機首頁的事件日誌區塊(#784):用量、保存期限、清除與 Claude Code hook 開關;關閉與清除先確認，唯讀裝置停用並在註腳說明。
/// 主機服務太舊(沒有這些功能)時整個區塊不出現，更新提示在主機服務區塊。
struct HostLogSection: View {
    let model: HostLogSettingsModel

    var body: some View {
        if model.content != .needsNewerHostService {
            section
        }
    }

    private var section: some View {
        Section {
            switch model.content {
            case .loading, .needsNewerHostService:
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBlock(height: 17).containerRelativeFrame(.horizontal) { width, _ in width * 0.4 }
                    SkeletonBlock(height: 13).containerRelativeFrame(.horizontal) { width, _ in width * 0.62 }
                }
                .skeleton(identifier: "hostStatus.eventLog.loading")
            case .loaded(let state):
                loaded(state)
            case .failed(let message):
                ErrorLabel(message.text, area: "HostLogSection", error: message.descriptor)
                    .accessibilityIdentifier("hostStatus.eventLog.error")
                Button("Try Again") { Task { await model.refresh() } }
                    .listAction()
                    .accessibilityIdentifier("hostStatus.eventLog.retry")
            }
            if let error = model.actionError {
                ErrorLabel(error.text, area: "HostLogSection", error: error.descriptor)
                    .font(.footnote)
                    .accessibilityIdentifier("hostStatus.eventLog.actionError")
            }
        } header: {
            Text("Event Log")
                .foregroundStyle(.secondaryText)
        } footer: {
            footer
        }
        // confirmationDialog:anchor 同一個對話框確認清除、關閉日誌與關閉 hook 三個動作，掛在整個區塊。
        .confirmationDialog(
            Text(dialogTitle), isPresented: isConfirming, titleVisibility: .visible
        ) {
            Button(confirmButtonTitle, role: .destructive) { Task { await model.confirm() } }
                .accessibilityIdentifier("hostStatus.eventLog.confirm")
            Button("Cancel", role: .cancel) { model.cancelConfirmation() }
        } message: {
            Text(dialogMessage)
        }
    }

    @ViewBuilder
    private func loaded(_ state: JournalState) -> some View {
        LabeledContent("Space Used") {
            Text(usedText(state))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hostStatus.eventLog.used")
        Picker("Keep For", selection: retentionSelection(state)) {
            ForEach(JournalRetention.allCases, id: \.self) { retention in
                Text(retentionTitle(retention)).tag(Optional(retention))
            }
        }
        .pickerStyle(.inline)
        .disabled(!model.canChange)
        .accessibilityIdentifier("hostStatus.eventLog.retention")
        Button("Clear Event Log…", role: .destructive) { model.requestClear() }
            .destructiveListAction()
            .disabled(!model.canClear)
            .accessibilityIdentifier("hostStatus.eventLog.clear")
        if let hooks = model.hooks, hooks.claudeFound {
            Toggle(
                "Claude Code Hook",
                isOn: Binding(get: { hooks.isActive }, set: { isOn in if !isOn { model.requestTurnOffHook() } })
            )
            .disabled(!model.canTurnOffHook)
            .accessibilityIdentifier("hostStatus.eventLog.hook")
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.isReadOnly, case .loaded = model.content {
            Text("This device is paired read-only, so it can’t change the event log or the Claude Code hook.")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("hostStatus.eventLog.readOnly")
        }
    }

    private func retentionSelection(_ state: JournalState) -> Binding<JournalRetention?> {
        Binding(
            get: { state.retention },
            set: { newValue in
                guard let newValue else { return }
                Task { await model.chooseRetention(newValue) }
            })
    }

    private var isConfirming: Binding<Bool> {
        Binding(get: { model.pendingConfirmation != nil }, set: { if !$0 { model.cancelConfirmation() } })
    }

    private func usedText(_ state: JournalState) -> String {
        let used = ByteCountFormatter.string(fromByteCount: Int64(state.usedBytes), countStyle: .file)
        let limit = ByteCountFormatter.string(fromByteCount: Int64(state.capacityBytes), countStyle: .file)
        return String(localized: "\(used) of \(limit)")
    }

    private func retentionTitle(_ retention: JournalRetention) -> String {
        switch retention {
        case .days7: String(localized: "7 Days")
        case .days30: String(localized: "30 Days")
        case .days90: String(localized: "90 Days")
        case .forever: String(localized: "Forever")
        case .off: String(localized: "Off")
        }
    }

    private var dialogTitle: String {
        switch model.pendingConfirmation {
        case .clearJournal?: String(localized: "Clear the Event Log?")
        case .turnOffJournal?: String(localized: "Turn Off the Event Log?")
        case .turnOffHook?: String(localized: "Turn Off the Claude Code Hook?")
        case nil: ""
        }
    }

    private var dialogMessage: String {
        switch model.pendingConfirmation {
        case .clearJournal?: String(localized: "Everything the host saved in the event log is deleted. Your agents aren’t affected.")
        case .turnOffJournal?: String(localized: "The host stops saving the event log and deletes what it saved. Your agents aren’t affected.")
        case .turnOffHook?: String(localized: "Purrdr stops getting live replies and approval requests from Claude Code. Your own Claude Code settings aren’t changed.")
        case nil: ""
        }
    }

    private var confirmButtonTitle: String {
        switch model.pendingConfirmation {
        case .clearJournal?: String(localized: "Clear Event Log")
        case .turnOffJournal?: String(localized: "Turn Off Event Log")
        case .turnOffHook?: String(localized: "Turn Off Hook")
        case nil: ""
        }
    }
}
