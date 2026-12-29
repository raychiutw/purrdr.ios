import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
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
    /// 需要配對時的「輸入配對碼」(#1492):開配對引導。
    let onPair: () -> Void
    let confirmHostRemoval: (HostDeletionRequest, Bool) -> Void

    @State private var addSheet = InterruptionTaskSheet<AddSheet>()
    @State private var presentedAddition: ConnectionAddition?
    @State private var resumedAddition = InterruptionTaskSheet<ConnectionAddition>()
    @Environment(\.interruptionCenter) private var interruptionCenter
    /// 選了中繼卻開不了引導(沒有中繼服務清單或配對入口)時的說明。
    @State private var relayUnavailable = false
    @State private var removing: HostConnectionRow?
    @State private var removingHost: HostDeletionRequest?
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
            if let overview, case let attention = ConnectionAttention(overview), !attention.isEmpty {
                attentionSection(attention, overview: overview)
            }
            Section {
                ForEach(rows) { row in
                    rowView(row)
                }
                .onMove(perform: move)
                if let addition = additionInProgress {
                    Button { resumedAddition.present(addition, in: interruptionCenter) } label: { AddingConnectionRowLabel(addition: addition) }
                        .listAction()
                        .accessibilityIdentifier("connections.adding")
                }
                Button {
                    addSheet.present(AddSheet(id: ConnectionID(UUID())), in: interruptionCenter)
                } label: {
                    Label("Add Connection Method…", systemImage: "plus")
                }
                .listAction()
                .accessibilityIdentifier("connections.add")
            } header: {
                Text("Connection Methods")
                    .foregroundStyle(.palette(.inkSecondary))
            } footer: {
                Text("Purrdr uses the one marked In Use. Drag the handles to set the order. Open a row to edit it.")
            }
            .listRow()
            if rows.count >= 2 { failoverSection }
        }
        .appGroupedList()
        .pullToReload { await hosts.agentList.reload(only: .host(hostID)) }
        #if os(iOS)
        // 2 組以上:排序圖示常駐(編輯模式恆開,沒有刪除鈕——移除走明細選單或長按選單)。
        .environment(\.editMode, .constant(rows.count >= 2 ? .active : .inactive))
        #endif
        .sheet(item: addSheetItem, onDismiss: {
            presentedAddition = nil
            relayUnavailable = false
        }) { item in addEditorSheet(item) }
        .sheet(item: resumedAdditionItem) { addition in resumedAdditionSheet(addition) }
        // confirmationDialog:anchor 從左滑與長按選單觸發,沒有單一按鈕可掛,掛在整頁
        .confirmationDialog(
            "Delete this connection?", isPresented: removalPresented, titleVisibility: .visible, presenting: removing
        ) { row in
            Button("Delete Connection", systemImage: "trash", role: .destructive) { remove(row) }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { _ in
            Text("You can add it again later.")
        }
        .hostRemovalConfirmation(request: $removingHost, hosts: hosts, isLastConnection: true, confirm: confirmHostRemoval)
        .accessibilityIdentifier("connections.page")
    }

    // MARK: - 需要處理(#1492)

    private var overview: HostOverview? { hosts.overview(for: .host(hostID)) }

    /// 從主機頁狀態區塊搬來的補救動作:配對、重新確認、離線的「找出原因」、備援說明與「切回」。
    @ViewBuilder
    private func attentionSection(_ attention: ConnectionAttention, overview: HostOverview) -> some View {
        Section {
            switch attention.action {
            case .enterPairingCode:
                Text("This host came from another device. Enter its pairing code to use it here.")
                Button("Enter Pairing Code", action: onPair)
                    .listAction()
                    .accessibilityIdentifier("connections.attention.pair")
            case .checkHost:
                Text("Another device changed this host. Check it before connecting. Nothing is sent until you do.")
                if let current = rows.first(where: \.isCurrent) {
                    Button("Check Host") { onEdit(current.id) }
                        .listAction()
                        .accessibilityIdentifier("connections.attention.reconfirm")
                }
            case nil:
                EmptyView()
            }
            if attention.showsDiagnosis, let diagnosis = overview.offlineDiagnosis {
                DisclosureGroup {
                    ConnectionFailureView(
                        message: DisplayedError(
                            diagnosis.headline, category: "ConnectionDiagnosis",
                            code: diagnosis.failedSegment.map { String(describing: $0.kind) } ?? "unknown"),
                        diagnosis: diagnosis, details: diagnosis.rawReason, area: "ConnectionMethodsPage", idPrefix: "hostOverview")
                        .padding(.top, 6)
                } label: {
                    Text("Find Out Why")
                        .accessibilityIdentifier("connections.attention.diagnosisToggle")
                }
            }
            if let note = attention.failover { failoverNote(note) }
        }
        .listRow()
    }

    /// 自動備援的說明(#1271):備援中或已改用某組、被跳過的連線方式;備援中有「切回」。
    @ViewBuilder
    private func failoverNote(_ note: HostOverview.FailoverNote) -> some View {
        switch note.kind {
        case .failedOver:
            Label("Using backup: \(note.currentName)", systemImage: "arrow.triangle.swap")
                .accessibilityIdentifier("connections.attention.failover")
            Text("\(note.preferredName) couldn’t connect, so Purrdr switched. It stays on this one until you switch back or the connection drops.")
        case .manual:
            Label("Switched to \(note.currentName)", systemImage: "arrow.triangle.swap")
                .accessibilityIdentifier("connections.attention.manualSwitch")
        case nil:
            EmptyView()
        }
        ForEach(note.notices, id: \.self) { notice in Text(notice) }
        if note.canSwitchBack {
            Button("Switch Back to \(note.preferredName)") { hosts.switchBackToPreferred(of: hostID) }
                .listAction()
                .accessibilityIdentifier("connections.attention.switchBack")
        }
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
                    .tint(AccentFillStyle())
            }
        }
        .swipeActions(edge: .trailing) {
            Button("Delete Connection", systemImage: "trash") { requestRemoval(row) }
                .redSwipeAction()
        }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { onEdit(row.id) }
            if !row.isCurrent {
                Button("Use This One", systemImage: "checkmark.circle") { use(row) }
            }
            Button("Delete Connection", systemImage: "trash", role: .destructive) { requestRemoval(row) }
        }
        .accessibilityAction(named: Text("Use This One")) { if !row.isCurrent { use(row) } }
        .accessibilityAction(named: Text("Edit")) { onEdit(row.id) }
        .accessibilityAction(named: Text("Delete Connection")) { requestRemoval(row) }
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
        .listRow()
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
        .listRow()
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

    private func requestRemoval(_ row: HostConnectionRow) {
        switch hosts.connectionRemoval(of: row.id, on: hostID) {
        case .connectionOnly: removing = row
        case .wholeHost(let request): removingHost = request
        case nil: break
        }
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
                    presentedAddition = hosts.connectionAdditions.begin(method, on: host)
                    relayUnavailable = method == .relay && presentedAddition == nil
                }
                .navigationDestination(isPresented: additionPushed) {
                    if let addition = presentedAddition {
                        additionScreen(addition, onDone: {
                            presentedAddition = nil
                            addSheet.close(in: interruptionCenter)
                        })
                    }
                }
            }
            .interruptionTask(addSheet.task)
        }
    }

    private var additionPushed: Binding<Bool> {
        Binding(get: { presentedAddition != nil }, set: { if !$0 { presentedAddition = nil } })
    }

    private var addSheetItem: Binding<AddSheet?> {
        Binding(get: { addSheet.item }, set: { if $0 == nil { addSheet.close(in: interruptionCenter) } })
    }

    private var resumedAdditionItem: Binding<ConnectionAddition?> {
        Binding(get: { resumedAddition.item }, set: { if $0 == nil { resumedAddition.close(in: interruptionCenter) } })
    }
}

extension ConnectionMethodsPage {
    @ViewBuilder
    fileprivate func resumedAdditionSheet(_ addition: ConnectionAddition) -> some View {
        NavigationStack {
            additionScreen(addition, onDone: { resumedAddition.close(in: interruptionCenter) })
        }
        .interruptionTask(resumedAddition.task)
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
        } else if let form = addition.sshForm ?? addition.httpsForm {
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
            Group {
                Section {
                    ForEach(methods, id: \.self) { method in
                        Button {
                            if method == .relay { showsRelayIntro = true } else { onChoose(method) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                if method == .relay { Text("Relay Mode") } else { Text(verbatim: method.title) }
                                Text(method.summary)
                                    .font(.subheadline)
                                    .foregroundStyle(.palette(.inkSecondary))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .listAction()
                        .accessibilityIdentifier("hostEditor.method.\(method.rawValue)")
                    }
                } header: {
                    Text("Connection")
                        .foregroundStyle(.palette(.inkSecondary))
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
            .listRow()
        }
        .appGroupedList()
        .navigationTitle("Add Connection Method")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { SheetCloseToolbar(identifier: "hostEditor.close") }
        .safeAreaInset(edge: .bottom) {
            if relayUnavailable {
                Text("Set up a relay service in Settings first, then add Relay Mode again.")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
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
            VStack(alignment: .leading, spacing: 2) {
                title
                if case .failed = addition.phase {
                    Text("It didn’t finish. Tap to see why.")
                        .foregroundStyle(.palette(.inkSecondary))
                } else {
                    Text("Tap to continue.")
                        .foregroundStyle(.palette(.inkSecondary))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if case .failed = addition.phase {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityHidden(true)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 一列連線方式(#1375):種類名稱一行(沒有圖示,#1417)、位址一行(過長從中間省略);
/// 目前使用的只放勾選圖示(VoiceOver 念「In Use」)。AX 字級允許換行,文字區佔滿剩餘寬度。
struct ConnectionRowLabel: View {
    let row: HostConnectionRow
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var lineLimit: Int? { dynamicTypeSize.isAccessibilitySize ? nil : 1 }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                title
                    .lineLimit(lineLimit)
                if !row.detail.isEmpty {
                    Text(verbatim: row.detail)
                        .foregroundStyle(.palette(.inkSecondary))
                        .lineLimit(lineLimit)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if row.isCurrent {
                Image(systemName: "checkmark")
                    .foregroundStyle(.palette(.inkSecondary))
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
