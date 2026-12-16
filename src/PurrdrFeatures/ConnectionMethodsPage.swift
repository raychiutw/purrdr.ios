import PurrdrCore
import SwiftUI

/// 連線方式頁(設定第 3 層,#1269、ADR-0033、ADR-0034):一台主機存的所有連線方式。
///
/// 系統清單:`.onMove` 拖拉排序(順序就是優先序;2 組以上時系統的排序圖示常駐,不必先按「編輯」)、「目前使用」可指定
/// (列的長按選單,或點進明細右上選單的「啟用」)、有 2 組以上才出現「自動備援」開關(預設關)。
/// 新增與編輯單組連線用 sheet(任務型流程:連線測試、host key 確認與掃 QR 都在 sheet 自己的堆疊內)。
struct ConnectionMethodsPage: View {
    let hosts: HostsModel
    let hostID: UUID
    /// 新增或編輯存好後(設定頁用它清狀態快取)。
    let onSaved: (HostConfiguration) -> Void
    /// 存檔或刪除失敗的說明。
    let onFailure: (Error) -> Void

    @State private var sheet: EditorSheet?
    /// 改用中繼(#1331)的引導;非 `nil` 就顯示 sheet。
    @State private var relaySwitch: RelaySwitchModel?
    @State private var removing: HostConnectionRow?
    /// 剛加到第 2 組連線方式:最後問一次要不要連不上時自動改用。
    @State private var asksFailover = false

    enum EditorSheet: Identifiable, Equatable {
        case edit(ConnectionID)
        case add(ConnectionID)

        var id: UUID {
            switch self {
            case .edit(let id), .add(let id): id.rawValue
            }
        }

        var target: HostConnectionTarget {
            switch self {
            case .edit(let id): .edit(id)
            case .add(let id): .add(id)
            }
        }
    }

    private var host: HostConfiguration? { hosts.hosts.first { $0.id == hostID } }
    private var rows: [HostConnectionRow] { hosts.connectionRows(of: hostID) }

    var body: some View {
        List {
            if asksFailover { failoverPrompt }
            Section {
                ForEach(rows) { row in
                    rowView(row)
                }
                .onMove(perform: move)
                Button {
                    sheet = .add(ConnectionID(UUID()))
                } label: {
                    Label("Add Connection Method…", systemImage: "plus")
                }
                .listAction()
                .accessibilityIdentifier("connections.add")
                if let host, hosts.relayServices != nil, RelaySwitchModel.canSwitch(host) {
                    Button {
                        relaySwitch = hosts.screens.makeRelaySwitch(for: host)
                    } label: {
                        Label("Use Relay Mode…", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .listAction()
                    .accessibilityIdentifier("connections.useRelay")
                }
            } header: {
                Text("Connection Methods")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Purrdr uses the one marked In Use. Drag the handles to set the order. Open a row to use or remove it.")
            }
            .listRowBackground(AppSurface.groupedRow)
            if rows.count >= 2 { failoverSection }
        }
        .appGroupedList()
        #if os(iOS)
        // 2 組以上:排序圖示常駐(編輯模式恆開,沒有刪除鈕——移除走明細選單或長按選單)。
        .environment(\.editMode, .constant(rows.count >= 2 ? .active : .inactive))
        #endif
        .sheet(item: $sheet) { item in editorSheet(item) }
        .sheet(item: $relaySwitch) { model in
            NavigationStack {
                RelaySwitchView(model: model) {
                    relaySwitch = nil
                    if let host { onSaved(host) }
                }
            }
        }
        // confirmationDialog:anchor 從左滑與長按選單觸發,沒有單一按鈕可掛,掛在整頁
        .confirmationDialog(
            "Remove this connection method?", isPresented: removalPresented, titleVisibility: .visible, presenting: removing
        ) { row in
            Button("Remove", systemImage: "trash", role: .destructive) { remove(row) }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { _ in
            Text("You can add it again later.")
        }
        .accessibilityIdentifier("connections.page")
    }

    // MARK: - 列

    private func rowView(_ row: HostConnectionRow) -> some View {
        Button { sheet = .edit(row.id) } label: { ConnectionRowLabel(row: row) }
            .listAction()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(row.isCurrent ? .isSelected : [])
        .accessibilityIdentifier("connections.row.\(row.id.rawValue.uuidString)")
        .swipeActions(edge: .leading) {
            if !row.isCurrent {
                Button("Use This One", systemImage: "checkmark.circle") { use(row) }
                    .tint(ProminentFillStyle())
            }
        }
        .swipeActions(edge: .trailing) {
            if rows.count > 1 {
                Button("Remove", systemImage: "trash") { removing = row }
                    .tint(.red)
            }
        }
        .contextMenu {
            if !row.isCurrent {
                Button("Use This One", systemImage: "checkmark.circle") { use(row) }
            }
            if rows.count > 1 {
                Button("Remove", systemImage: "trash", role: .destructive) { removing = row }
            }
        }
        .accessibilityAction(named: Text("Use This One")) { if !row.isCurrent { use(row) } }
    }

    // MARK: - 自動備援

    /// 只在第一次存到 2 組時出現的一次性提問(inline,不用 alert)。
    private var failoverPrompt: some View {
        Section {
            Text("You now have more than one way to connect. If Purrdr can’t reach this host, should it try the next one for you?")
            Button("Turn On Automatic Failover") {
                setFailover(true)
                asksFailover = false
            }
            .listAction()
            .accessibilityIdentifier("connections.failoverPrompt.on")
            Button("Not Now") { asksFailover = false }
                .listAction()
                .accessibilityIdentifier("connections.failoverPrompt.later")
        }
        .listRowBackground(AppSurface.groupedRow)
    }

    private var failoverSection: some View {
        Section {
            Toggle("Automatic Failover", isOn: failoverBinding)
                .accessibilityIdentifier("connections.failover")
            if rows.contains(where: { $0.method == .relay }) {
                Toggle("Allow Relay Mode as a Backup", isOn: relayConsentBinding)
                    .disabled(host?.automaticFailover != true)
                    .accessibilityIdentifier("connections.failover.relay")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("When on, Purrdr tries your connection methods in order, starting from the top, each time it has to reconnect. It never switches while a connection is working. This setting stays on this device.")
                if rows.contains(where: { $0.method == .relay }) {
                    Text("Relay Mode uses your Cloudflare account’s free quota. Purrdr only switches to it if you allow it here. You can still choose it yourself at any time.")
                }
            }
        }
        .listRowBackground(AppSurface.groupedRow)
    }

    private var failoverBinding: Binding<Bool> {
        Binding(get: { host?.automaticFailover ?? false }, set: { setFailover($0) })
    }

    private var relayConsentBinding: Binding<Bool> {
        Binding(
            get: { host?.allowsRelayFailover ?? false },
            set: { value in
                do { try hosts.setRelayFailoverConsent(value, of: hostID) } catch { onFailure(error) }
            })
    }

    private func setFailover(_ on: Bool) {
        do { try hosts.setAutomaticFailover(on, of: hostID) } catch { onFailure(error) }
    }

    // MARK: - 動作

    private func move(from source: IndexSet, to destination: Int) {
        var ids = rows.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        do { try hosts.reorderConnections(of: hostID, to: ids) } catch { onFailure(error) }
    }

    private func use(_ row: HostConnectionRow) {
        do { try hosts.selectConnection(row.id, of: hostID) } catch { onFailure(error) }
    }

    /// 確認對話框的按鈕同步呼叫(#1002):按下時系統已把 `removing` 收掉,所以先取走再做。
    private func remove(_ row: HostConnectionRow) {
        removing = nil
        do { try hosts.removeConnection(row.id, of: hostID) } catch { onFailure(error) }
    }

    private var removalPresented: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    }

    // MARK: - 編輯 sheet

    /// 明細左上的選單:啟用這一組(不是目前使用的才有)、移除(多於一組才有,先關 sheet 再問確認)。
    private func detailMenu(for row: HostConnectionRow) -> some View {
        Menu {
            if !row.isCurrent {
                Button("Use This One", systemImage: "checkmark.circle") {
                    sheet = nil
                    use(row)
                }
            }
            if rows.count > 1 {
                Button("Remove", systemImage: "trash", role: .destructive) {
                    sheet = nil
                    removing = row
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("connections.detail.menu")
    }

    @ViewBuilder
    private func editorSheet(_ item: EditorSheet) -> some View {
        if let host {
            let target = item.target
            NavigationStack {
                HostEditorView(
                    model: hosts.screens.makeEditor(editing: host, connectionTarget: target), showsIdentity: false, isSheet: true
                ) { saved in
                    hosts.didSave(saved, selectingHost: false)
                    onSaved(saved)
                    sheet = nil
                    if case .add = item, saved.connections.count == 2, !saved.automaticFailover { asksFailover = true }
                } onIconSaved: {
                    sheet = nil
                }
                .toolbar {
                    if case .edit(let id) = item, let row = rows.first(where: { $0.id == id }), !row.isCurrent || rows.count > 1 {
                        #if os(iOS)
                        ToolbarItem(placement: .topBarLeading) { detailMenu(for: row).iconMonochrome() }
                        #else
                        ToolbarItem(placement: .navigation) { detailMenu(for: row) }
                        #endif
                    }
                }
            }
        }
    }
}

/// 一列連線方式:圖示加文字(不只靠顏色),目前使用的標「In Use」。
struct ConnectionRowLabel: View {
    let row: HostConnectionRow

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: row.method.symbolName)
                .frame(minWidth: 28)
                .foregroundStyle(Color.brandSolid)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.method.title)
                if !row.detail.isEmpty {
                    Text(verbatim: row.detail)
                        .foregroundStyle(.secondaryText)
                }
            }
            Spacer(minLength: 8)
            if row.isCurrent {
                Label("In Use", systemImage: "checkmark")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.secondaryText)
                    .keepsIconColor()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension HostConfiguration.ConnectionMethod {
    /// 連線方式列的圖示(SF Symbols)。
    var symbolName: String {
        switch self {
        case .tailscaleSSH: "network"
        case .openSSH: "terminal"
        case .https: "lock"
        case .relay: "point.3.connected.trianglepath.dotted"
        }
    }
}
