import Observation
import PurrdrAgentFeatures
import PurrdrCore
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
    private let editor: HostEditorModel?

    /// 主機上要跑的指令。
    static let hostCommand = "herdr update"

    package init(editor: HostEditorModel?, version: String, showsHostCommand: Bool) {
        self.editor = editor
        self.version = version
        self.showsHostCommand = showsHostCommand
    }

    convenience init(hosts: HostsModel, host: HostConfiguration, overview: HostOverview) {
        var version = ""
        if case .herdrTooOld(let found) = overview.status { version = found }
        let viaHostService = overview.connection?.usesHostService == true
        self.init(
            editor: viaHostService ? nil : hosts.screens.makeEditor(editing: host), version: version, showsHostCommand: viaHostService)
    }

    var canUpdate: Bool { editor != nil && state != .updating }

    /// 連線測試看到太舊才更新,更新後重新測試;結果收成 `state`。
    func update() async {
        guard let editor, state != .updating else { return }
        state = .updating
        await editor.test()
        if case .needsUpdate = editor.phase { await editor.updateHerdr() }
        switch editor.phase {
        case .tested, .connected: state = .updated
        case .restartServerRequired: state = .restartRequired
        case .failed(let error): state = .failed(error)
        default:
            state = .failed(DisplayedError(
                String(localized: "Couldn’t update herdr. Try again."), category: "HerdrUpdate", code: "unfinished"))
        }
    }
}

struct HerdrUpdatePage: View {
    @State private var model: HerdrUpdateModel
    private let hosts: HostsModel

    init(hosts: HostsModel, host: HostConfiguration, overview: HostOverview) {
        self.hosts = hosts
        _model = State(initialValue: HerdrUpdateModel(hosts: hosts, host: host, overview: overview))
    }

    var body: some View {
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
                    status
                }
            }
            .listRowBackground(AppSurface.groupedRow)
        }
        .appGroupedList()
        .accessibilityIdentifier("herdrUpdate.page")
    }

    @ViewBuilder
    private var status: some View {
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
