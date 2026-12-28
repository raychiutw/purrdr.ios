import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 一個 ADE 的狀態、版本與步驟(#1603、#1700)。內容只看狀態;名稱由主機給,不依識別碼分支,指令查 `Manual` 表。
struct ADEGuide: Equatable {
    /// 列尾的狀態文字。
    var value: String
    var headline: String
    var steps: [AddHostGuideInstruction]
    /// 步驟上方的標題:已經配對時說明這些是重新配對用的。
    var stepsTitle: String?
    /// 沒裝時,已經裝在別處的人用得到的配對步驟(預設收起)。
    var alreadyInstalledSteps: [AddHostGuideInstruction] = []
    /// 用過而現在不能用:列尾加提示。沒裝、沒配對是使用者自己的選擇,不提示。
    var needsAttention: Bool
    /// 頁面底部的一句:狀態是不是最新的。
    var note: String?

    /// 某個 ADE 要在主機上執行的指令。**只用來決定說明內容,不得用來決定任何功能**(ADR-0037 的例外),
    /// 以 purrdr.host 的 `purrdr orca connect` 與 Orca、herdr 自己的指令為準。
    private struct Manual {
        var installPage: String?
        /// 在這個 ADE 自己的終端機執行,印出配對連結。
        var pair: (@Sendable (HostOperatingSystem?) -> String)?
        /// 把連結交給主機服務;沒有配對連結的 ADE 只要執行它。
        var connect: String
    }

    private static let manuals: [String: Manual] = [
        ADEStatus.herdrID: Manual(connect: HerdrInstallCommand.start),
        "orca": Manual(
            installPage: "https://github.com/stablyai/orca/releases/latest",
            // Linux 的 `orca` 是系統的螢幕報讀器。
            pair: { "\($0 == .linux ? "orca-ide" : "orca") pair --mobile --address 127.0.0.1" },
            connect: "purrdr orca connect"),
    ]

    init(_ ade: ADEStatus, system: HostOperatingSystem? = nil, isCurrent: Bool = true) {
        let name = ade.name
        let manual = Self.manuals[ade.id]
        let pairing = Self.pairingSteps(ade, manual: manual, system: system)
        needsAttention = false
        switch ade.state {
        case .available:
            value = String(localized: "Paired")
            headline = String(localized: "\(name) is paired with Purrdr.")
            steps = manual == nil ? [] : pairing
            stepsTitle = steps.isEmpty ? nil : String(localized: "To Pair Again")
        case .notRunning where manual != nil && manual?.pair == nil:
            // 沒有配對連結的 ADE,啟動就是配對。
            value = String(localized: "Not Paired")
            headline = String(localized: "\(name) isn’t running on this host.")
            steps = pairing
            needsAttention = true
        case .notRunning:
            value = String(localized: "Not Running")
            headline = String(localized: "\(name) isn’t running on this host.")
            steps = [AddHostGuideInstruction(text: String(localized: "On that host, open \(name)."))]
            needsAttention = true
        case .reconnectRequired:
            value = String(localized: "Needs Pairing Again")
            headline = String(localized: "\(name) needs to be paired again.")
            steps = pairing
            needsAttention = true
        case .unsupportedVersion:
            value = String(localized: "Update Needed")
            headline = String(localized: "This version of \(name) doesn’t work with Purrdr yet.")
            steps = [
                AddHostGuideInstruction(text: String(localized: "On that host, open \(name) and update it to the newest version.")),
                AddHostGuideInstruction(text: Self.pasteInTerminal(system), command: "purrdr update --yes"),
            ]
            needsAttention = true
        case .notPaired:
            value = String(localized: "Not Paired")
            headline = String(localized: "\(name) is installed but not paired with Purrdr yet.")
            steps = pairing
        case .notInstalled:
            value = String(localized: "Not Installed")
            headline = String(localized: "\(name) isn’t installed on this host yet.")
            steps = [Self.installStep(ade, manual: manual)]
            alreadyInstalledSteps = pairing
        case .unknown:
            value = String(localized: "Unknown")
            headline = String(localized: "Purrdr can’t tell how \(name) is doing.")
            steps = []
            alreadyInstalledSteps = manual?.pair == nil ? [] : pairing
        }
        note = if !isCurrent {
            String(localized: "Purrdr can’t reach this host right now, so this may be out of date.")
        } else if ade.state != .available {
            String(localized: "This page updates by itself.")
        } else {
            nil
        }
    }

    private static func pasteInTerminal(_ system: HostOperatingSystem?) -> String {
        switch system {
        case .windows: String(localized: "On that host, open PowerShell, paste this line, then press Enter.")
        case .macOS, .linux: String(localized: "On that host, open Terminal, paste this line, then press Enter.")
        case nil: String(localized: "On that host, open Terminal or PowerShell, paste this line, then press Enter.")
        }
    }

    private static func installStep(_ ade: ADEStatus, manual: Manual?) -> AddHostGuideInstruction {
        guard let page = manual?.installPage else {
            return AddHostGuideInstruction(text: String(localized: "On that host, install \(ade.name)."))
        }
        return AddHostGuideInstruction(
            text: String(localized: "On that host, open this page in a browser, then download and install \(ade.name)."), command: page)
    }

    private static func pairingSteps(_ ade: ADEStatus, manual: Manual?, system: HostOperatingSystem?) -> [AddHostGuideInstruction] {
        guard let manual else {
            return [AddHostGuideInstruction(text: String(localized: "On that host, open \(ade.name) and connect it to Purrdr again."))]
        }
        guard let pair = manual.pair else {
            return [AddHostGuideInstruction(text: pasteInTerminal(system), command: manual.connect)]
        }
        return [
            // 用它自己的終端機:那裡一定有它的指令,一般終端機要另外設定才有。
            AddHostGuideInstruction(
                text: String(localized: "On that host, open \(ade.name). In \(ade.name), open a new terminal, paste this line, then press Enter."),
                command: pair(system)),
            AddHostGuideInstruction(text: String(localized: "Copy the link that appears. It works like a password, so don’t share it.")),
            AddHostGuideInstruction(
                text: String(localized: "In the same window, paste this line, then press Enter."), command: manual.connect),
            AddHostGuideInstruction(
                text: String(localized: "Paste the link you copied, then press Enter. The link stays hidden while you paste.")),
        ]
    }
}

/// 主機頁 ADE 區的一列要顯示什麼、點了去哪裡。
struct ADERowContent: Equatable {
    var ade: ADEStatus
    var value: String
    var needsAttention: Bool
    var route: SettingsRoute

    init(_ ade: ADEStatus, overview: HostOverview) {
        let guide = ADEGuide(ade)
        self.ade = ade
        value = guide.value
        needsAttention = guide.needsAttention
        route = .ade(overview.host, ade.id)
        // herdr 還沒好或太舊時,由 Purrdr 代為安裝、啟動與更新的頁處理。
        guard ade.id == ADEStatus.herdrID, case .host(let hostID) = overview.host else { return }
        if overview.herdrNeedsUpdate {
            value = String(localized: "Update Needed")
            needsAttention = true
            route = .herdrUpdate(hostID)
        } else if ade.state != .available {
            needsAttention = true
            route = .herdrUpdate(hostID)
        }
    }
}

/// 主機頁的「ADE」區:每個 ADE 一列(#1700)。還沒讀到時是骨架。
struct ADESection: View {
    let overview: HostOverview
    let content: ADEStatusModel.Content

    var body: some View {
        Section {
            if case .loaded(let ades) = content {
                ForEach(ades) { ade in
                    let row = ADERowContent(ade, overview: overview)
                    NavigationLink(value: row.route) {
                        HostRowLabel(verbatim: ade.name, detail: Text(verbatim: row.value), attention: row.needsAttention)
                    }
                    .accessibilityIdentifier("hosts.ade.\(ade.id)")
                }
            } else {
                HostRowLabel(verbatim: ADEStatus.herdrID, detail: Text("Paired"), attention: false)
                    .skeleton(identifier: "hosts.ade.loading", announces: false)
            }
        } header: {
            Text("ADE")
        }
    }
}

/// 舊版主機服務:一個已設定來源的狀態,有事要做時點得進去。
struct AgentSourceRow: View {
    let host: HostSelection
    let source: AgentSourceStatus

    var body: some View {
        let guide = ADEGuide(ADEStatus(source))
        Group {
            if guide.needsAttention {
                NavigationLink(value: SettingsRoute.ade(host, source.id)) { row(guide) }
            } else {
                row(guide).accessibilityElement(children: .combine)
            }
        }
        .accessibilityIdentifier("hosts.source.\(source.id)")
    }

    private func row(_ guide: ADEGuide) -> some View {
        HostRowLabel(verbatim: source.name, detail: Text(verbatim: guide.value), attention: guide.needsAttention)
    }
}

/// 一個 ADE 的狀態、版本與步驟頁;狀態跟著主機更新,裝好就換成配對步驟。讀不到主機時說明不是最新的。
struct ADEPage: View {
    let host: HostSelection
    let id: String
    let hosts: HostsModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let model = hosts.member(for: host).adeStatusModel()
        Group {
            if let overview = hosts.overview(for: host), let ade = Self.ade(id, content: model?.content, sources: overview.sources) {
                page(ade, ADEGuide(ade, system: model?.system, isCurrent: overview.sourcesAreCurrent))
            } else {
                SettingsPageUnavailable()
            }
        }
        .task(id: scenePhase == .active) {
            if scenePhase == .active { await model?.run() }
        }
    }

    /// 主機能查詢時以查到的為準;舊版主機服務用主機清單帶的來源狀態。
    static func ade(_ id: String, content: ADEStatusModel.Content?, sources: [AgentSourceStatus]) -> ADEStatus? {
        if case .loaded(let ades) = content { return ades.first { $0.id == id } }
        return sources.first { $0.id == id }.map(ADEStatus.init)
    }

    private func page(_ ade: ADEStatus, _ guide: ADEGuide) -> some View {
        ScrollView {
            VStack(spacing: GuideMetrics.cardSpacing) {
                VStack(alignment: .leading, spacing: 8) {
                    if ade.state == .available {
                        Label { Text(verbatim: guide.headline) } icon: { Image(systemName: "checkmark.circle") }
                            .keepsIconColor()
                            .accessibilityIdentifier("ade.headline")
                    } else {
                        Text(verbatim: guide.headline)
                            .font(.headline)
                            .accessibilityIdentifier("ade.headline")
                    }
                    if let version = ade.version { ADEVersionText(version: version) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .guideCard()
                if let title = guide.stepsTitle {
                    Text(verbatim: title)
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
                InstructionSteps(steps: guide.steps)
                if !guide.alreadyInstalledSteps.isEmpty {
                    DisclosureGroup("Already Installed?") {
                        InstructionSteps(steps: guide.alreadyInstalledSteps)
                            .padding(.top, 8)
                    }
                    .accessibilityIdentifier("ade.alreadyInstalled")
                }
                if let note = guide.note {
                    Text(verbatim: note)
                        .font(.footnote) // help:exempt 進度說明,不是功能說明
                        .foregroundStyle(.palette(.inkSecondary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("ade.note")
                }
            }
            .frame(maxWidth: 560)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("ade.page")
        .navigationTitle(ade.name)
        .hidesCollapsedTitle()
    }
}

struct ADEVersionText: View {
    let version: String

    var body: some View {
        Text("Version \(version)")
            .foregroundStyle(.palette(.inkSecondary))
            .accessibilityIdentifier("ade.version")
    }
}
