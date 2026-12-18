import PurrdrCore
import SwiftUI

/// 連線方式頁(設定第 3 層,#1269、ADR-0033、ADR-0034;編輯單組連線推入第 4 層,#1375):一台主機存的所有連線方式。
///
/// 系統清單:`.onMove` 拖拉排序(順序就是優先序;2 組以上時系統的排序圖示常駐,不必先按「編輯」)、「目前使用」可指定
/// (列的左滑與長按選單)、有 2 組以上才出現「自動備援」開關(預設關)。
/// 新增連線方式用 sheet(任務型流程:連線測試、host key 確認與掃 QR 都在 sheet 自己的堆疊內);中繼模式也併在新增的選項裡。
/// 編輯單組連線是推入頁(`SettingsRoute.connectionEdit`,`ConnectionEditPage`)。
struct ConnectionMethodsPage: View {
    let hosts: HostsModel
    let hostID: UUID
    /// 新增或編輯存好後(設定頁用它清狀態快取)。
    let onSaved: (HostConfiguration) -> Void
    /// 存檔或刪除失敗的說明。
    let onFailure: (Error) -> Void
    /// 點列或長按選單的「編輯」:推入那一組的編輯頁。
    let onEdit: (ConnectionID) -> Void

    @State private var addSheet: AddSheet?
    /// 新增流程(#1432):中繼、SSH、Tailscale SSH 由 `ConnectionAdditions` 持有;非 `nil` 就在新增 sheet 自己的堆疊內推入。
    @State private var presentedAddition: ConnectionAddition?
    @State private var resumedAddition: ConnectionAddition?
    @State private var httpsEditor: HostEditorModel?
    /// 選了中繼卻開不了引導(沒有中繼服務清單或配對入口)時的說明。
    @State private var relayUnavailable = false
    @State private var removing: HostConnectionRow?
    /// 剛加到第 2 組連線方式:最後問一次要不要連不上時自動改用。
    @State private var asksFailover = false

    struct AddSheet: Identifiable, Equatable {
        let id: ConnectionID
    }

    private var host: HostConfiguration? { hosts.hosts.first { $0.id == hostID } }
    private var rows: [HostConnectionRow] { hosts.connectionRows(of: hostID) }
    private var additionInProgress: ConnectionAddition? { hosts.connectionAdditions.inProgress(for: hostID) }

    var body: some View {
        List {
            if asksFailover { failoverPrompt }
            Section {
                ForEach(rows) { row in
                    rowView(row)
                }
                .onMove(perform: move)
                if let addition = additionInProgress {
                    Button { resumedAddition = addition } label: { AddingConnectionRowLabel(addition: addition) }
                        .listAction()
                        .accessibilityIdentifier("connections.adding")
                }
                Button {
                    addSheet = AddSheet(id: ConnectionID(UUID()))
                } label: {
                    Label("Add Connection Method…", systemImage: "plus")
                }
                .listAction()
                .accessibilityIdentifier("connections.add")
            } header: {
                Text("Connection Methods")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Purrdr uses the one marked In Use. Drag the handles to set the order. Open a row to edit it.")
            }
            .listRowBackground(AppSurface.groupedRow)
            if rows.count >= 2 { failoverSection }
        }
        .appGroupedList()
        #if os(iOS)
        // 2 組以上:排序圖示常駐(編輯模式恆開,沒有刪除鈕——移除走明細選單或長按選單)。
        .environment(\.editMode, .constant(rows.count >= 2 ? .active : .inactive))
        #endif
        .sheet(item: $addSheet, onDismiss: {
            presentedAddition = nil
            httpsEditor = nil
            relayUnavailable = false
        }) { item in addEditorSheet(item) }
        .sheet(item: $resumedAddition) { addition in resumedAdditionSheet(addition) }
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
        Button { onEdit(row.id) } label: { ConnectionRowLabel(row: row) }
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
            Button("Edit", systemImage: "pencil") { onEdit(row.id) }
            if !row.isCurrent {
                Button("Use This One", systemImage: "checkmark.circle") { use(row) }
            }
            if rows.count > 1 {
                Button("Remove", systemImage: "trash", role: .destructive) { removing = row }
            }
        }
        .accessibilityAction(named: Text("Use This One")) { if !row.isCurrent { use(row) } }
        .accessibilityAction(named: Text("Edit")) { onEdit(row.id) }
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

    // MARK: - 新增 sheet

    @ViewBuilder
    private func addEditorSheet(_ item: AddSheet) -> some View {
        if let host {
            NavigationStack {
                ConnectionAdditionChooser(
                    methods: hosts.screens.connectionAdditionMethods(for: host),
                    relayUnavailable: relayUnavailable
                ) { method in
                    switch method {
                    case .https:
                        httpsEditor = hosts.screens.makeEditor(editing: host, method: .https, connectionTarget: .add(item.id))
                    default:
                        // 選了中繼:在同一個 sheet 的堆疊內推入中繼自己的流程(選中繼服務、設定碼、主機指令、掃 QR、核准),
                        // 不關了再開第二個 sheet(同一次更新連關帶開,第二個可能不出現)。
                        presentedAddition = hosts.connectionAdditions.begin(method, on: host)
                        relayUnavailable = method == .relay && presentedAddition == nil
                    }
                }
                .navigationDestination(isPresented: additionPushed) {
                    if let addition = presentedAddition {
                        additionScreen(addition, onDone: {
                            presentedAddition = nil
                            addSheet = nil
                        })
                    }
                }
                .navigationDestination(isPresented: httpsPushed) {
                    if let editor = httpsEditor {
                        HostEditorView(model: editor, showsIdentity: false) { saved in
                            hosts.didSave(saved, selectingHost: false)
                            httpsEditor = nil
                            addSheet = nil
                            additionSaved(saved)
                        } onIconSaved: {
                            addSheet = nil
                        }
                    }
                }
            }
            .interruptionTask()
        }
    }

    private var additionPushed: Binding<Bool> {
        Binding(get: { presentedAddition != nil }, set: { if !$0 { presentedAddition = nil } })
    }

    private var httpsPushed: Binding<Bool> {
        Binding(get: { httpsEditor != nil }, set: { if !$0 { httpsEditor = nil } })
    }
}

extension ConnectionMethodsPage {
    @ViewBuilder
    fileprivate func resumedAdditionSheet(_ addition: ConnectionAddition) -> some View {
        NavigationStack {
            additionScreen(addition, onDone: { resumedAddition = nil })
        }
        .interruptionTask()
    }

    @ViewBuilder
    fileprivate func additionScreen(_ addition: ConnectionAddition, onDone: @escaping () -> Void) -> some View {
        if let model = addition.relaySetup {
            RelaySetupView(
                model: model,
                onSaved: { saved in
                    onDone()
                    additionSaved(saved)
                }, addition: addition, onCancel: onDone)
        } else if let form = addition.sshForm {
            HostEditorView(
                model: form, showsIdentity: false, addition: addition, onCancelAddition: onDone
            ) { saved in
                onDone()
                additionSaved(saved)
            } onIconSaved: {
                onDone()
            }
        }
    }

    fileprivate func additionSaved(_ saved: HostConfiguration) {
        onSaved(saved)
        if saved.connections.count == 2, !saved.automaticFailover { asksFailover = true }
    }
}

struct ConnectionAdditionChooser: View {
    let methods: [HostConfiguration.ConnectionMethod]
    let relayUnavailable: Bool
    let onChoose: (HostConfiguration.ConnectionMethod) -> Void
    @State private var showsRelayIntro = false

    var body: some View {
        Form {
            Section {
                ForEach(methods, id: \.self) { method in
                    Button {
                        if method == .relay { showsRelayIntro = true } else { onChoose(method) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: method.title)
                            Text(method.summary)
                                .font(.subheadline)
                                .foregroundStyle(.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .listAction()
                    .accessibilityIdentifier("hostEditor.method.\(method.rawValue)")
                }
            } header: {
                Text("Connection")
                    .foregroundStyle(.secondaryText)
            }
            if showsRelayIntro {
                Section {
                    Text("Relay Mode connects through a relay in your own Cloudflare account.")
                        .accessibilityIdentifier("hostEditor.relay.intro")
                    Button("Continue") { onChoose(.relay) }
                        .listAction()
                        .accessibilityIdentifier("hostEditor.relay.continue")
                }
            }
        }
        .appGroupedList()
        .navigationTitle("Add Connection Method")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { SheetCloseToolbar(identifier: "hostEditor.close") }
        .safeAreaInset(edge: .bottom) {
            // 純告知:頁內說明,不用 alert。
            if relayUnavailable {
                Text("Set up a relay service in Settings first, then add Relay Mode again.")
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.bar)
                    .accessibilityIdentifier("connections.relayUnavailable")
            }
        }
    }
}

struct AddingConnectionRowLabel: View {
    let addition: ConnectionAddition

    private var title: Text {
        switch addition.mode {
        case .adding:
            if addition.method == .relay { Text("Adding Relay Mode…") } else { Text("Adding \(addition.method.title)…") }
        case .settingUpAgain: Text("Changing Relay Service…")
        case .pairingAgain: Text("Pairing Again…")
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            if case .failed = addition.phase {
                Image(systemName: "exclamationmark.triangle")
                    .frame(minWidth: 28)
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .frame(minWidth: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                if case .failed = addition.phase {
                    Text("It didn’t finish. Tap to see why.")
                        .foregroundStyle(.secondaryText)
                } else {
                    Text("Tap to continue.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 一列連線方式(#1375):左邊圖示表示種類(不只靠顏色),種類名稱一行、位址一行(過長從中間省略);
/// 目前使用的只放勾選圖示(VoiceOver 念「In Use」)。AX 字級允許換行,文字區佔滿剩餘寬度。
struct ConnectionRowLabel: View {
    let row: HostConnectionRow
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var lineLimit: Int? { dynamicTypeSize.isAccessibilitySize ? nil : 1 }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: row.method.symbolName)
                .frame(minWidth: 28)
                .foregroundStyle(Color.brandSolid)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                title
                    .lineLimit(lineLimit)
                if !row.detail.isEmpty {
                    Text(verbatim: row.detail)
                        .foregroundStyle(.secondaryText)
                        .lineLimit(lineLimit)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if row.isCurrent {
                Image(systemName: "checkmark")
                    .foregroundStyle(.secondaryText)
                    .accessibilityLabel("In Use")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var title: some View {
        // 「Relay Mode」要翻譯;其他是產品名稱,不翻。
        if row.method == .relay { Text("Relay Mode") } else { Text(verbatim: row.method.title) }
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
