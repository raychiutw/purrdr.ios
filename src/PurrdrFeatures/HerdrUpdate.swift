import Observation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 更新 herdr 頁的 model(#1492):herdr 太舊時從主機頁「ADE」列進來。
/// SSH 主機由 Purrdr 更新(沿用編輯器的連線測試與 `herdr update` 流程);HTTPS 主機沒有 SSH,只給主機上的指令。
@MainActor
@Observable
final class HerdrUpdateModel {
    enum State: Equatable {
        case ready
        case updating
        /// 更新完成、重新測試通過。
        case updated
        /// Windows 的 herdr 伺服器沒有 live handoff:請使用者在主機上重啟再回來。
        case restartRequired
        case failed(DisplayedError)
    }

    /// 主機上的 herdr 版本(白話顯示用)。
    let version: String
    /// HTTPS 主機:Purrdr 不能代為更新,只顯示主機上的指令。
    let showsHostCommand: Bool
    private(set) var state: State = .ready
    /// 連線測試、太舊才更新、重測(`HostConnectionFlow.ensureHerdrUpToDate`);HTTPS 主機沒有。
    private let run: (@MainActor () async -> HostConnectionFlow.HerdrUpdateResult)?

    /// 主機上要跑的指令。
    static let hostCommand = "herdr update"

    package init(
        version: String, showsHostCommand: Bool, run: (@MainActor () async -> HostConnectionFlow.HerdrUpdateResult)?
    ) {
        self.version = version
        self.showsHostCommand = showsHostCommand
        self.run = run
    }

    /// 從主機頁的狀態做出來;更新時才建立連線流程,不在畫面重算時建。
    convenience init(hosts: HostsModel, host: HostConfiguration, overview: HostOverview) {
        let version = overview.adeLink.herdrVersion ?? ""
        let viaHostService = overview.connection?.usesHostService == true
        var run: (@MainActor () async -> HostConnectionFlow.HerdrUpdateResult)?
        if !viaHostService {
            run = { await hosts.screens.makeEditor(editing: host).ensureHerdrUpToDate() }
        }
        self.init(version: version, showsHostCommand: viaHostService, run: run)
    }

    var canUpdate: Bool { run != nil && state != .updating }

    func update() async {
        guard let run, state != .updating else { return }
        state = .updating
        switch await run() {
        case .updated, .notNeeded: state = .updated
        case .restartRequired: state = .restartRequired
        case .failed(let error): state = .failed(error)
        }
    }
}

struct HerdrUpdatePage: View {
    let hosts: HostsModel
    let host: HostConfiguration
    let overview: HostOverview
    /// 第一次出現時才建立(父層重算不會重建)。
    @State private var model: HerdrUpdateModel?

    /// HTTPS 與中繼主機經主機服務代為更新(#1733);SSH 主機、主機沒有這項能力時是 `nil`,維持原本的畫面。
    private var remote: HerdrRemoteUpdateModel? {
        guard overview.connection?.usesHostService == true,
              let model = hosts.member(for: .host(host.id)).herdrUpdateModel(), model.status != .unsupported
        else { return nil }
        return model
    }

    var body: some View {
        page
            .task { if model == nil { model = HerdrUpdateModel(hosts: hosts, host: host, overview: overview) } }
    }

    @ViewBuilder
    private var page: some View {
        if let remote {
            List {
                Section {
                    HerdrRemoteUpdateContent(model: remote)
                        .onAppear { remote.onUpdated = { Task { await hosts.rereadSnapshot(of: host.id) } } }
                }
                .listRow()
            }
            .appGroupedList()
            .pullToReload { await remote.refresh() }
            .accessibilityIdentifier("herdrUpdate.page")
        } else if let model {
            list(model)
        }
    }

    private func list(_ model: HerdrUpdateModel) -> some View {
        List {
            Section {
                if model.showsHostCommand {
                    Text("Run this on the host, then pull down on the host page to check again.")
                    Text(verbatim: HerdrUpdateModel.hostCommand)
                        .font(.purrdr(.command))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("herdrUpdate.command")
                    Button("Copy Command", systemImage: "document.on.document") { Clipboard.copy(HerdrUpdateModel.hostCommand) }
                        .buttonStyle(.borderless)
                        .listAction()
                        .accessibilityIdentifier("herdrUpdate.copy")
                } else {
                    Text("Purrdr will update herdr on this host for you.")
                    Button("Update herdr") { Task { await model.update() } }
                        .listAction()
                        .disabled(!model.canUpdate)
                        .accessibilityIdentifier("herdrUpdate.update")
                    status(model)
                }
            }
            .listRow()
        }
        .appGroupedList()
        .accessibilityIdentifier("herdrUpdate.page")
    }

    @ViewBuilder
    private func status(_ model: HerdrUpdateModel) -> some View {
        switch model.state {
        case .ready:
            EmptyView()
        case .updating:
            ProgressView()
                .accessibilityIdentifier("herdrUpdate.progress")
        case .updated:
            Label("herdr is up to date.", systemImage: "checkmark.circle")
                .accessibilityIdentifier("herdrUpdate.done")
        case .restartRequired:
            Text("herdr was updated. Restart herdr on the host, then pull down on the host page to check again.")
                .accessibilityIdentifier("herdrUpdate.restart")
        case .failed(let error):
            ErrorLabel(error.text, area: "HerdrUpdate", error: error.descriptor)
                .accessibilityIdentifier("herdrUpdate.error")
        }
    }
}
