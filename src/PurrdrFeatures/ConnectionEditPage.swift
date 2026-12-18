import PurrdrAgentFeatures
import PurrdrCore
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

    private var host: HostConfiguration? { hosts.hosts.first { $0.id == hostID } }

    var body: some View {
        if let host, let entry = host.connections.first(where: { $0.id == connectionID }) {
            if entry.connection.method == .relay {
                RelayConnectionEditPage(hosts: hosts, host: host, connection: entry, onUpdated: onSaved)
            } else {
                HostEditorView(
                    model: hosts.screens.makeEditor(editing: host, connectionTarget: .edit(connectionID)), showsIdentity: false
                ) { saved in
                    hosts.didSave(saved, selectingHost: false)
                    onSaved(saved)
                    onFinished()
                } onIconSaved: {
                    onFinished()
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

    @State private var presented: ConnectionAddition?

    private var isReadOnly: Bool { hosts.overview(for: .host(host.id))?.status == .readOnly }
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
            .listRowBackground(AppSurface.groupedRow)
            if let url = connection.connection.relay?.relayURL {
                Section {
                    DisclosureGroup("Details") {
                        Text(verbatim: url)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("connections.relay.url")
                    }
                    .accessibilityIdentifier("connections.relay.details")
                }
                .listRowBackground(AppSurface.groupedRow)
            }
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
