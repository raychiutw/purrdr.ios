import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 編輯單組連線(設定第 4 層,#1375、ADR-0025 補遺):從連線方式頁推入,左上只有系統返回鈕。
/// 一般連線(Tailscale SSH、SSH、HTTPS)只放這一組的欄位(沒有連線方式三選一);有未存修改時返回先問要不要放棄。
/// 中繼那一組沒有欄位可改,改放「換一個中繼服務」與「重新配對」(`RelayConnectionEditPage`)。
struct ConnectionEditPage: View {
    let hosts: HostsModel
    let hostID: UUID
    let connectionID: ConnectionID
    /// 存好後(設定頁用它清狀態快取)。
    let onSaved: (HostConfiguration) -> Void
    /// 存好或換完之後退回連線方式頁。
    let onFinished: () -> Void
    let confirmHostRemoval: (HostDeletionRequest, Bool) -> Void

    private var host: HostConfiguration? { hosts.hosts.first { $0.id == hostID } }

    private var deleteSection: some View {
        ConnectionDeleteSection(hosts: hosts, hostID: hostID, connectionID: connectionID, onRemoved: onFinished, confirmHostRemoval: confirmHostRemoval)
    }

    private var bottomSections: some View {
        Group {
            UseConnectionSection(hosts: hosts, hostID: hostID, connectionID: connectionID, onUsed: onFinished)
            deleteSection
        }
    }

    var body: some View {
        if let host, let entry = host.connections.first(where: { $0.id == connectionID }) {
            if entry.connection.method == .relay {
                RelayConnectionEditPage(
                    hosts: hosts, host: host, connection: entry, onUpdated: onSaved, onRemoved: onFinished,
                    confirmHostRemoval: confirmHostRemoval)
            } else {
                HostEditorView(
                    model: hosts.screens.makeEditor(editing: host, connectionTarget: .edit(connectionID)), showsIdentity: false
                ) { saved in
                    hosts.didSave(saved, selectingHost: false)
                    onSaved(saved)
                    onFinished()
                } onIconSaved: {
                    onFinished()
                } bottomSection: {
                    bottomSections
                }
            }
        } else {
            SettingsPageUnavailable()
        }
    }
}

/// 中繼那一組的編輯頁(#1375):換一個中繼服務、重新配對;兩個動作都更新**同一組**連線(沿用識別與順序)。
/// 中繼服務網址是進階資訊,預設收起。唯讀裝置停用並說明。
struct RelayConnectionEditPage: View {
    let hosts: HostsModel
    let host: HostConfiguration
    let connection: HostConnectionEntry
    let onUpdated: (HostConfiguration) -> Void
    let onRemoved: () -> Void
    let confirmHostRemoval: (HostDeletionRequest, Bool) -> Void

    @State private var presented: ConnectionAddition?

    private var isReadOnly: Bool { hosts.overview(for: .host(host.id))?.isReadOnlyDevice == true }
    private var additionInProgress: ConnectionAddition? { hosts.connectionAdditions.inProgress(for: host.id) }
    private var ownAddition: ConnectionAddition? {
        additionInProgress.flatMap { $0.mode.replacedConnection == connection.id ? $0 : nil }
    }
    /// 沒有中繼服務清單或配對入口(Demo、測試)時做不了。
    private var canUseActions: Bool {
        hosts.relayServices != nil && !isReadOnly && (additionInProgress == nil || ownAddition != nil)
    }

    var body: some View {
        List {
            Section {
                if let addition = ownAddition {
                    Button { presented = addition } label: { AddingConnectionRowLabel(addition: addition) }
                        .listAction()
                        .accessibilityIdentifier("connections.relay.inProgress")
                }
                Button {
                    begin(.settingUpAgain(connection.id))
                } label: {
                    Label("Change Relay Service…", systemImage: "arrow.triangle.2.circlepath")
                }
                .listAction()
                .disabled(!canUseActions)
                .accessibilityIdentifier("connections.relay.changeService")
                Button {
                    // 重新配對:主機已經設好,直接掃它的配對 QR(`purrdr pair --wait`)並核准。
                    begin(.pairingAgain(connection.id))
                } label: {
                    Label("Pair Again…", systemImage: "qrcode.viewfinder")
                }
                .listAction()
                .disabled(!canUseActions)
                .accessibilityIdentifier("connections.relay.repair")
            } footer: {
                if isReadOnly {
                    Text("This device can only view this host, so it can’t change this connection.")
                        .accessibilityIdentifier("connections.relay.readOnly")
                } else {
                    Text("Change Relay Service moves this host to another relay. Pair Again pairs this phone with the same host again.")
                }
            }
            .listRow()
            if let url = connection.connection.relay?.relayURL {
                Section {
                    DisclosureGroup("Details") {
                        Text(verbatim: url)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("connections.relay.url")
                    }
                    .accessibilityIdentifier("connections.relay.details")
                }
                .listRow()
            }
            UseConnectionSection(hosts: hosts, hostID: host.id, connectionID: connection.id, onUsed: onRemoved)
            ConnectionDeleteSection(
                hosts: hosts, hostID: host.id, connectionID: connection.id, onRemoved: onRemoved, confirmHostRemoval: confirmHostRemoval)
        }
        .appGroupedList()
        .navigationTitle("Relay Mode")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $presented) { addition in
            NavigationStack {
                if let model = addition.relaySetup {
                    RelaySetupView(
                        model: model,
                        onSaved: { saved in
                            presented = nil
                            onUpdated(saved)
                        }, addition: addition, onCancel: { presented = nil })
                }
            }
            .interruptionTask()
        }
        .accessibilityIdentifier("connections.relay.page")
    }

    private func begin(_ mode: ConnectionAdditionMode) {
        presented = hosts.connectionAdditions.begin(.relay, on: host, mode: mode)
    }
}

/// 連線編輯頁最下方的「刪除連線」(#1493):只剩一組時改成確認移除主機(#1628);確認後經 `HostsModel.removeConnection`
/// (權杖退役走 `ConnectionCredentials.retire(.connectionRemoved)`),完成退回連線方式頁。
struct ConnectionDeleteSection: View {
    let hosts: HostsModel
    let hostID: UUID
    let connectionID: ConnectionID
    let onRemoved: () -> Void
    let confirmHostRemoval: (HostDeletionRequest, Bool) -> Void

    @State private var confirming = false
    @State private var removingHost: HostDeletionRequest?
    @State private var failure: DisplayedError?

    var body: some View {
        if let removal = hosts.connectionRemoval(of: connectionID, on: hostID) {
            Section {
                Button("Delete Connection", role: .destructive) {
                    failure = nil
                    switch removal {
                    case .connectionOnly: confirming = true
                    case .wholeHost(let request): removingHost = request
                    }
                }
                    .destructiveListAction()
                    .accessibilityIdentifier("connections.edit.delete")
                    .confirmationDialog(
                        "Delete this connection?", isPresented: $confirming, titleVisibility: .visible
                    ) {
                        Button("Delete Connection", systemImage: "trash", role: .destructive) { delete() }
                            .accessibilityIdentifier("connections.edit.delete.confirm")
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("You can add it again later.")
                    }
                    .hostRemovalConfirmation(request: $removingHost, hosts: hosts, isLastConnection: true, confirm: confirmHostRemoval)
                if let failure {
                    ErrorLabel(failure.text, area: "ConnectionEditPage", error: failure.descriptor)
                }
            }
            .listRow()
        }
    }

    /// 確認對話框的按鈕同步呼叫(#1002),不包 Task。
    private func delete() {
        failure = nil
        do {
            if try hosts.removeConnection(connectionID, of: hostID) { onRemoved() }
        } catch {
            failure = DisplayedError(error: error)
        }
    }
}

/// 連線編輯頁的「改用這組連線」(#1498):不是目前使用的那組才有;按下立刻改用(手動指定、不算備援中),
/// 之後照備援規則走。編輯儲存不會自動改用。
struct UseConnectionSection: View {
    let hosts: HostsModel
    let hostID: UUID
    let connectionID: ConnectionID
    /// 改用成功後退回連線方式頁(與刪除一致),那頁會標出新的目前使用。
    let onUsed: () -> Void

    @State private var failure: DisplayedError?

    var body: some View {
        if hosts.canUseConnection(connectionID, of: hostID) {
            Section {
                Button("Use This Connection") { use() }
                    .listAction()
                    .accessibilityIdentifier("connections.edit.use")
                if let failure {
                    ErrorLabel(failure.text, area: "ConnectionEditPage", error: failure.descriptor)
                }
            }
            .listRow()
        }
    }

    private func use() {
        failure = nil
        do { if try hosts.useConnection(connectionID, of: hostID) { onUsed() } } catch { failure = DisplayedError(error: error) }
    }
}
