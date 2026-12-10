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

/// 主機服務子頁(#855):版本、自動更新、怎麼更新 ›、已配對裝置 ›(下一層清單頁)。
struct HostServicePage: View {
    let hosts: HostsModel
    let hostID: UUID
    let models: HostStatusModels

    @State private var removal: HostServiceRemovalModel?

    var body: some View {
        List {
            Group {
                if let service = models.hostService {
                    HostServiceSection(model: service, workingAgents: hosts.workingAgentCount(on: hostID), repair: repairAction, removal: removal) {
                        extraRows(service)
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
        .accessibilityIdentifier("hosts.hostService.page")
    }

    /// 權杖被撤銷後的「重新連線」:只有 SSH 主機給(HTTPS 主機的重新配對在連線設定)。
    private var repairAction: (@MainActor @Sendable () async -> Void)? {
        guard hosts.hosts.first(where: { $0.id == hostID })?.ssh != nil else { return nil }
        return { [hosts, hostID] in hosts.resetHostServicePairing(for: hostID) }
    }

    @ViewBuilder
    private func extraRows(_ service: HostServiceStatusModel) -> some View {
        // 有新版時:說明怎麼在主機上更新(#198)。
        if let row = hosts.rows.first(where: { $0.id == hostID }), row.hostServiceUpdate != nil, row.hostServiceUpdateCommands != nil {
            NavigationLink(value: SettingsRoute.hostServiceUpdate(hostID)) {
                Label("How to Update the Host Service", systemImage: "arrow.up.circle")
            }
            .accessibilityIdentifier("hosts.update.\(hostID.uuidString)")
        }
        // 沒裝、太舊或連不上時:同一個檢查、同意、安裝流程(#778)。
        if HostHomeLayout.offersHostServiceInstall(
            content: service.content,
            hasInstaller: hosts.hosts.first(where: { $0.id == hostID }).flatMap({ hosts.hostServiceInstaller(for: $0) }) != nil)
        {
            NavigationLink(value: SettingsRoute.hostServiceInstall(hostID)) {
                Label("Install or Update the Host Service", systemImage: "arrow.down.circle")
            }
            .accessibilityIdentifier("hosts.install.\(hostID.uuidString)")
        }
        if let devices = models.pairedDevices {
            NavigationLink(value: SettingsRoute.pairedDevices(hostID)) {
                HostRowLabel(title: "Paired Devices", detail: countText(devices))
            }
            .accessibilityIdentifier("hosts.pairedDevices")
        }
    }

    private func countText(_ devices: PairedDevicesModel) -> Text? {
        if case .loaded(let records) = devices.state { return Text("\(records.count)") }
        return nil
    }
}

/// 已配對裝置清單頁(#855,主機服務底下的下一層):滑動或長按撤銷別支裝置(先確認)。
struct PairedDevicesPage: View {
    let model: PairedDevicesModel

    var body: some View {
        List {
            Group {
                Section {
                    PairedDevicesRows(model: model)
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .task { await model.load() }
        .accessibilityIdentifier("hosts.pairedDevices.page")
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

/// 進階子頁(#855):Codex 啟動器、還原筆記;唯讀裝置停用並說明。
struct HostAdvancedPage: View {
    let settings: HostSettings?
    let isReadOnly: Bool

    var body: some View {
        List {
            Group {
                Section {
                    if let launcher = settings?.codexLauncher { CodexLauncherRows(model: launcher, isReadOnly: isReadOnly) }
                    if let notes = settings?.youShouldKnow { YouShouldKnowRows(model: notes, isReadOnly: isReadOnly) }
                }
                if isReadOnly {
                    Section {
                        Text("Read-only devices can’t change this")
                            .font(.footnote) // help:exempt 唯讀裝置的停用原因
                            .foregroundStyle(.secondaryText)
                            .accessibilityIdentifier("hosts.readOnly")
                    }
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .codexLauncherConsent(settings?.codexLauncher)
        .accessibilityIdentifier("hosts.advanced.page")
    }
}
