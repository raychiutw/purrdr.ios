import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 主機頁上的「主機服務」導覽列(#855):右側顯示已安裝的版本,點進子頁。
struct HostServiceRow: View {
    let hostID: UUID
    let model: HostServiceStatusModel

    var body: some View {
        Section {
            NavigationLink(value: SettingsRoute.hostService(hostID)) {
                HostRowLabel(title: "Host Service", detail: versionText)
            }
            .accessibilityIdentifier("hosts.hostService")
        }
    }

    private var versionText: Text? {
        if case .loaded(let status) = model.content { return Text(verbatim: status.installedVersion) }
        return nil
    }
}

/// 主機服務子頁(#855、P12):版本、自動更新、怎麼更新(就地展開)、已配對裝置(就地列出)。
/// 安裝或更新是 sheet(`SettingsFlow.hostServiceInstallHost`),沒有比這頁更深的一層。
struct HostServicePage: View {
    let hosts: HostsModel
    let hostID: UUID
    let models: HostStatusModels
    let flow: SettingsFlow
    let settings: HostSettings?
    let isReadOnly: Bool

    @State private var removal: HostServiceRemovalModel?
    /// 「怎麼更新」展開與否:預設收起;只有舊主機自動詢問帶來的那一次展開(`SettingsFlow.consumeUpdateInstructionsExpansion`)。
    @State private var showsUpdateInstructions = false

    var body: some View {
        List {
            Group {
                if let service = models.hostService {
                    HostServiceSection(model: service, workingAgents: hosts.workingAgentCount(on: hostID), repair: repairAction, removal: removal) {
                        extraRows(service)
                    }
                }
                if let notes = settings?.youShouldKnow, HostHomeLayout.showsMaintenance(hasNotesModel: true, isGranted: notes.isGranted) {
                    maintenance(notes)
                }
                if let devices = models.pairedDevices {
                    Section {
                        PairedDevicesRows(model: devices)
                    } header: {
                        Text("Paired Devices")
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .task {
            if removal == nil, let host = hosts.hosts.first(where: { $0.id == hostID }), let installer = hosts.hostServiceInstaller(for: host) {
                removal = HostServiceRemovalModel(installer: installer)
            }
            await models.pairedDevices?.load()
        }
        // 安裝或更新的 sheet 關閉後重讀版本(裝好了就看得到新版本)。
        .onChange(of: flow.hostServiceInstallHost) { old, new in
            guard old == hostID, new == nil else { return }
            Task { await models.hostService?.refresh() }
        }
        // 舊主機自動詢問帶來的那一次才展開「怎麼更新」;使用者收合後離開再回來不重展開。
        .onAppear { if flow.consumeUpdateInstructionsExpansion(for: hostID) { showsUpdateInstructions = true } }
        .accessibilityIdentifier("hosts.hostService.page")
    }

    /// 維護區(P12):還原筆記收在展開裡;會寫入主機,唯讀裝置停用並說明。
    private func maintenance(_ notes: YouShouldKnowModel) -> some View {
        Section {
            DisclosureGroup {
                YouShouldKnowRows(model: notes, isReadOnly: isReadOnly)
                if isReadOnly {
                    Text("Read-only devices can’t change this")
                        .font(.footnote) // help:exempt 唯讀裝置的停用原因
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("hosts.readOnly")
                }
            } label: {
                Label("More Options", systemImage: "wrench.and.screwdriver")
            }
            .accessibilityIdentifier("hosts.maintenance")
        } header: {
            Text("Maintenance")
                .foregroundStyle(.secondaryText)
        }
    }

    /// 權杖被撤銷後的「重新連線」:只有 SSH 主機給(HTTPS 主機的重新配對在連線設定)。
    private var repairAction: (@MainActor @Sendable () async -> Void)? {
        guard hosts.hosts.first(where: { $0.id == hostID })?.ssh != nil else { return nil }
        return { [hosts, hostID] in hosts.resetHostServicePairing(for: hostID) }
    }

    @ViewBuilder
    private func extraRows(_ service: HostServiceStatusModel) -> some View {
        // 有新版時:在頁內展開說明怎麼在主機上更新(#198)。
        if let row = hosts.rows.first(where: { $0.id == hostID }), let version = row.hostServiceUpdate, let commands = row.hostServiceUpdateCommands {
            DisclosureGroup(isExpanded: $showsUpdateInstructions) {
                HostServiceUpdateView(hostName: row.title, version: version, commands: commands) {
                    hosts.dismissHostServiceUpdate(for: hostID)
                    showsUpdateInstructions = false
                }
            } label: {
                // 識別碼只放標籤:放在 DisclosureGroup 上會蓋掉展開內容裡各元素自己的識別碼。
                Label("How to Update the Host Service", systemImage: "arrow.up.circle")
                    .accessibilityIdentifier("hosts.update.\(hostID.uuidString)")
            }
        }
        // 沒裝、太舊或連不上時:同一個檢查、同意、安裝流程(#778),在 sheet 裡做完回到這頁。
        if HostHomeLayout.offersHostServiceInstall(
            content: service.content,
            hasInstaller: hosts.hosts.first(where: { $0.id == hostID }).flatMap({ hosts.hostServiceInstaller(for: $0) }) != nil)
        {
            Button {
                flow.presentHostServiceInstall(of: hostID, canInstall: true)
            } label: {
                Label("Install or Update the Host Service", systemImage: "arrow.down.circle")
            }
            .listAction()
            .accessibilityIdentifier("hosts.install.\(hostID.uuidString)")
        }
    }
}

/// 主機名稱編輯頁(#855):單一欄位,返回或按 return 儲存。
struct HostNamePage: View {
    let hosts: HostsModel
    let hostID: UUID
    /// 按 return 儲存成功後回到主機頁。
    let close: () -> Void
    /// 離開頁面時名稱沒存成(附原因),由主機頁顯示。
    let onRejected: (String) -> Void
    let onSaved: () -> Void
    @State private var model: HostNameEditModel
    @FocusState private var focused: Bool

    init(
        hosts: HostsModel, hostID: UUID, name: String, close: @escaping () -> Void,
        onRejected: @escaping (String) -> Void = { _ in }, onSaved: @escaping () -> Void = {}
    ) {
        self.hosts = hosts
        self.hostID = hostID
        self.close = close
        self.onRejected = onRejected
        self.onSaved = onSaved
        _model = State(initialValue: HostNameEditModel(name: name))
    }

    var body: some View {
        List {
            Group {
                Section {
                    TextField("Name", text: $model.name, prompt: Text("Studio Mac"))
                        .inputFieldTint()
                        .hostNameInput()
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit { if save() { close() } }
                        .accessibilityIdentifier("hosts.name")
                } footer: { // help:exempt 名稱驗證錯誤,非說明
                    if let problem = model.problem {
                        Text(verbatim: problem)
                            .accessibilityIdentifier("hosts.name.problem")
                    }
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .onAppear { focused = true }
        .onDisappear {
            if !save(), let problem = model.problem { onRejected(problem) }
        }
        .accessibilityIdentifier("hosts.name.page")
    }

    @discardableResult
    private func save() -> Bool {
        let saved = model.commit { try hosts.rename(hostID, to: $0) }
        if saved { onSaved() }
        return saved
    }
}

/// 外觀子頁(#855):主機圖示與主機主題色。
struct HostAppearancePage: View {
    let hosts: HostsModel
    let hostID: UUID
    let settings: HostSettings?
    let canChangeHostSettings: Bool
    let isReadOnly: Bool

    private var iconBinding: Binding<HostIcon> {
        Binding(get: { hosts.icon(for: hostID) }, set: { hosts.setIcon($0, for: hostID) })
    }

    var body: some View {
        List {
            Group {
                Section {
                    HostIconGrid(selection: iconBinding)
                }
                if canChangeHostSettings, let theme = settings?.hostTheme {
                    Section {
                        HostThemeRows(model: theme, isReadOnly: isReadOnly)
                    }
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .accessibilityIdentifier("hosts.appearance.page")
    }
}
