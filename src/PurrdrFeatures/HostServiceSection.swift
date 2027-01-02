import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 主機首頁的主機服務區塊(#290、#742):版本、最新版本、立即更新、怎麼更新、自動更新、上次結果與已配對裝置(`extra`);唯讀裝置停用並在註腳說明。
/// 主機服務的版本、更新與裝置都在這一個區塊,不分散在首頁各處。
struct HostServiceSection<Extra: View>: View {
    let model: HostServiceStatusModel
    /// 這台主機正在工作的 Agent 數:更新前先告知(#779)。
    var workingAgents = 0
    /// 權杖被撤銷時的「重新連線」(只有 SSH 主機給:清掉舊權杖,下次連線經 SSH 重新配對)。
    var repair: (@MainActor @Sendable () async -> Void)?
    /// 「移除主機服務」(#885):只有 SSH 主機(有安裝器)給。
    var removal: HostServiceRemovalModel?
    @State private var confirmsUpdate = false
    @State private var confirmsRemoval = false
    /// 等使用者確認的頻道切換(#883)。
    @State private var pendingChannel: HostChannelOffer.Action?
    /// 「怎麼更新」(有新版或低於最低版本時)與安裝入口,放在版本與更新之後。
    @ViewBuilder var extra: Extra

    var body: some View {
        Section {
            switch model.content {
            case .loading:
                // 主機服務版本還在讀:版本列的骨架(#496)。
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBlock(height: 17).containerRelativeFrame(.horizontal) { width, _ in width * 0.4 }
                    SkeletonBlock(height: 13).containerRelativeFrame(.horizontal) { width, _ in width * 0.62 }
                }
                .skeleton(identifier: "hostStatus.hostService.loading")
            case .loaded(let status):
                loaded(status)
            case .outdated(let status):
                Text(outdatedText(status.installedVersion))
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("hostStatus.hostService.outdated")
                versionRows(status)
                lastUpdateRow(status)
            case .needsNewerHostService(let installedVersion):
                Text(needsNewerText(installedVersion))
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("hostStatus.hostService.needsUpdate")
            case .notInstalled:
                Text("Purrdr isn’t installed on this host yet.")
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("hostStatus.hostService.missing")
            case .notInstalledCopy:
                Text("This host service isn’t the installed copy, so it can’t be managed from Purrdr.")
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("hostStatus.hostService.notInstalled")
            case .failed(let message):
                ErrorLabel(message.text, area: "HostServiceSection", error: message.descriptor)
                    .accessibilityIdentifier("hostStatus.hostService.error")
                if model.needsRepairing, let repair {
                    Button("Connect Again") { Task { await repair(); await model.refresh() } }
                        .listAction()
                        .accessibilityIdentifier("hostStatus.hostService.repair")
                }
                Button("Try Again") { Task { await model.refresh() } }
                    .listAction()
                    .accessibilityIdentifier("hostStatus.hostService.retry")
            }
            extra
            if let removal, HostServiceRemoval.offer(content: model.content, hasInstaller: true, isReadOnly: model.isReadOnly) != .hidden {
                removeRow(removal)
            }
        } header: {
            Text("Host Service")
                .foregroundStyle(.palette(.inkSecondary))
        } footer: { // help:exempt 唯讀裝置的停用原因
            if model.isReadOnly, model.content.updateStatus != nil {
                Text("This device is paired read-only, so it can’t update the host service or change automatic updates.")
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("hostStatus.hostService.readOnly")
            }
        }
        .task { await model.refresh() }
    }

    @ViewBuilder
    private func removeRow(_ removal: HostServiceRemovalModel) -> some View {
        switch removal.phase {
        case .removing:
            progress(Text("Removing the host service…"))
        case .removed:
            outcome(Text("Host service removed."), symbol: "checkmark.circle.fill", tint: .palette(.accentText))
        case .idle, .failed:
            if case .failed(let reason) = removal.phase {
                ErrorLabel(reason.text, area: "HostServiceSection", error: reason.descriptor)
                    .accessibilityIdentifier("hostStatus.hostService.removeError")
            }
            Button("Remove Host Service", role: .destructive) { confirmsRemoval = true }
                .destructiveListAction()
                .disabled(HostServiceRemoval.offer(content: model.content, hasInstaller: true, isReadOnly: model.isReadOnly) == .readOnly)
                .accessibilityIdentifier("hostStatus.hostService.remove")
                .confirmationDialog("Remove the host service?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("Remove Host Service", role: .destructive) {
                        Task {
                            await removal.remove()
                            await model.refresh()
                        }
                    }
                    .accessibilityIdentifier("hostStatus.hostService.remove.confirm")
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(HostServiceRemoval.message(workingAgents: workingAgents))
                }
        }
    }

    /// 版本、最新版本與更新(低於最低版本的主機也有這幾列)。
    @ViewBuilder
    private func versionRows(_ status: HostServiceUpdateStatus) -> some View {
        LabeledContent("Version") { Text(verbatim: status.installedVersion) }
            .accessibilityIdentifier("hostStatus.hostService.version")
        LabeledContent("Latest Version") {
            if let latest = status.latestVersion {
                Text(verbatim: latest)
            } else {
                Text("Couldn’t Check")
            }
        }
        .accessibilityIdentifier("hostStatus.hostService.latest")
        if status.updateAvailable || model.update != .idle {
            updateRow(status)
        }
    }

    @ViewBuilder
    private func loaded(_ status: HostServiceUpdateStatus) -> some View {
        versionRows(status)
        Toggle("Automatic Updates", isOn: Binding(get: { status.autoUpdate }, set: { enabled in Task { await model.setAutoUpdate(enabled) } }))
            .disabled(!model.canChangeSettings)
            .accessibilityIdentifier("hostStatus.hostService.autoUpdate")
        if let error = model.autoUpdateError {
            ErrorLabel(error.text, area: "HostServiceSection", error: error.descriptor)
                .font(.footnote) // help:exempt 錯誤訊息,非說明
                .accessibilityIdentifier("hostStatus.hostService.autoUpdateError")
        }
        if let row = model.channelRow {
            channelRows(row)
        }
        lastUpdateRow(status)
    }

    @ViewBuilder
    private func lastUpdateRow(_ status: HostServiceUpdateStatus) -> some View {
        if let last = status.lastUpdate {
            VStack(alignment: .leading, spacing: 2) {
                LabeledContent("Last Update") {
                    if let date = last.checkedAt {
                        Text(date, format: .dateTime.month().day().hour().minute())
                    } else {
                        Text(verbatim: last.checkedAtText)
                    }
                }
                Text(verbatim: last.result)
                    .font(.footnote) // help:exempt 更新結果,非說明
                    .foregroundStyle(.palette(.inkSecondary))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hostStatus.hostService.lastUpdate")
        }
    }

    /// 更新頻道(#883):目前頻道;可切換時多一個按鈕,確認後才送。唯讀裝置停用並說明。
    @ViewBuilder
    private func channelRows(_ row: HostServiceStatusModel.ChannelRow) -> some View {
        LabeledContent("Update Channel") {
            Text(row.current == .beta ? "Beta" : "Stable")
        }
        .accessibilityIdentifier("hostStatus.hostService.channel")
        if let action = row.action {
            Button(HostChannelOffer.buttonTitle(for: action)) { pendingChannel = action }
                .listAction()
                .disabled(!row.isEnabled)
                .accessibilityIdentifier("hostStatus.hostService.channel.switch")
                .confirmationDialog(
                    pendingChannel.map(HostChannelOffer.title(for:)) ?? "", isPresented: Binding(get: { pendingChannel != nil }, set: { if !$0 { pendingChannel = nil } }),
                    titleVisibility: .visible, presenting: pendingChannel
                ) { action in
                    Button(HostChannelOffer.buttonTitle(for: action)) {
                        Task { await model.setChannel(action.target) }
                    }
                    .accessibilityIdentifier("hostStatus.hostService.channel.confirm")
                    Button("Cancel", role: .cancel) {}
                } message: { action in
                    Text(HostChannelOffer.message(for: action))
                }
        }
        if model.isReadOnly {
            Text("This device is paired read-only, so it can’t change the update channel.")
                .font(.footnote) // help:exempt 唯讀裝置的停用原因
                .foregroundStyle(.palette(.inkSecondary))
                .accessibilityIdentifier("hostStatus.hostService.channel.readOnly")
        }
        if let error = model.channelError {
            ErrorLabel(error.text, area: "HostServiceSection", error: error.descriptor)
                .font(.footnote) // help:exempt 錯誤訊息,非說明
                .accessibilityIdentifier("hostStatus.hostService.channel.error")
        }
    }

    @ViewBuilder
    private func updateRow(_ status: HostServiceUpdateStatus) -> some View {
        switch model.update {
        case .idle:
            updateButton(status)
        case .starting:
            progress(Text("Starting the update…"))
        case .waitingForRestart(let version):
            progress(Text("Updating to \(version). The host service restarts, then Purrdr reconnects…"))
        case .succeeded(let version):
            outcome(Text("Updated to \(version)."), symbol: "checkmark.circle.fill", tint: .palette(.accentText))
        case .rolledBack(let version, let runningVersion):
            outcome(
                Text("\(version) didn’t start, so \(runningVersion) was put back."), symbol: "arrow.uturn.backward.circle.fill",
                tint: .palette(.statusNeedsYou))
            retryButton(status)
        case .upToDate(let version):
            outcome(Text("Already up to date (\(version))."), symbol: "checkmark.circle.fill", tint: .palette(.accentText))
        case .unconfirmed(let version):
            outcome(
                Text("Couldn’t confirm the update to \(version). Pull to refresh to check again."), symbol: "questionmark.circle.fill",
                tint: .palette(.statusNeedsYou))
            retryButton(status)
        case .failed(let message):
            ErrorLabel(message.text, area: "HostServiceSection", error: message.descriptor)
                .accessibilityIdentifier("hostStatus.hostService.updateResult")
            retryButton(status)
        }
    }

    /// 結果列旁的更新按鈕:已退回、無法確認、失敗後主機仍有可更新的版本時,要能再試(#1231)。
    @ViewBuilder
    private func retryButton(_ status: HostServiceUpdateStatus) -> some View {
        if status.updateAvailable {
            updateButton(status)
        }
    }

    @ViewBuilder
    private func updateButton(_ status: HostServiceUpdateStatus) -> some View {
        Button {
            confirmsUpdate = true
        } label: {
            Label("Update to \(status.latestVersion ?? "")", systemImage: "arrow.down.circle")
        }
        .disabled(!model.canUpdate)
        .accessibilityIdentifier("hostStatus.hostService.update")
        .confirmationDialog("Update the host service?", isPresented: $confirmsUpdate, titleVisibility: .visible) {
            Button("Update") { Task { await model.updateNow() } }
                .accessibilityIdentifier("hostStatus.hostService.update.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(HostServiceUpdateConfirmation.message(workingAgents: workingAgents))
        }
    }

    private func progress(_ text: Text) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            text
                .foregroundStyle(.palette(.inkSecondary))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hostStatus.hostService.updating")
    }

    /// 顏色只上在符號，文字用主要色(DESIGN.md 狀態色)。
    private func outcome(_ text: Text, symbol: String, tint: some ShapeStyle) -> some View {
        Label {
            text
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint)
        }
        .accessibilityIdentifier("hostStatus.hostService.updateResult")
    }

    /// 太舊,但看得到更新狀態。
    private func outdatedText(_ installedVersion: String) -> String {
        let required = HostServiceRequirement.minimumVersion.description
        return String(localized: "Purrdr needs host service \(required) or later (this host has \(installedVersion)). Update it to keep using this host.")
    }

    /// 太舊、不能在這頁更新:下面接著是安裝入口(SSH)或主機上的更新指令(HTTPS、中繼)。
    private func needsNewerText(_ installedVersion: String?) -> String {
        let required = HostServiceRequirement.minimumVersion.description
        if let installedVersion {
            return String(localized: "Purrdr needs host service \(required) or later (this host has \(installedVersion)). It can’t be updated with one tap. Use the option below.")
        }
        return String(localized: "Purrdr needs host service \(required) or later. It can’t be updated with one tap. Use the option below.")
    }
}

/// 立即更新前的確認文字(#779):有 Agent 在工作時先說會中斷。
enum HostServiceUpdateConfirmation {
    static func message(workingAgents: Int) -> String {
        workingAgents > 0
            ? String(localized: "Agents working now: \(workingAgents). Updating restarts the host service and may interrupt them.")
            : String(localized: "The host service restarts for a moment while it updates.")
    }
}
