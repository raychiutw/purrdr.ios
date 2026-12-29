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

    init(_ ade: ADEStatus, system: HostOperatingSystem? = nil, isCurrent: Bool = true) {
        self.init(HostADEs.Tool(ade), system: system, isCurrent: isCurrent)
    }

    init(_ tool: HostADEs.Tool, system: HostOperatingSystem? = nil, isCurrent: Bool = true) {
        let ade = tool.status
        let name = ade.name
        let pairing = Self.pairingSteps(tool, system: system)
        // Purrdr 代為處理的工具沒有配對連結,啟動就是配對。
        let startingPairs = if case .byPurrdr = tool.setup { true } else { false }
        let pairsByLink = if case .byLink = tool.setup { true } else { false }
        needsAttention = false
        switch ade.state {
        case .available:
            value = String(localized: "Paired")
            headline = String(localized: "\(name) is paired with Purrdr.")
            steps = tool.setup == .unknown ? [] : pairing
            stepsTitle = steps.isEmpty ? nil : String(localized: "To Pair Again")
        case .notRunning where startingPairs:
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
            steps = [Self.installStep(tool)]
            alreadyInstalledSteps = pairing
        case .unknown:
            value = String(localized: "Unknown")
            headline = String(localized: "Purrdr can’t tell how \(name) is doing.")
            steps = []
            alreadyInstalledSteps = pairsByLink ? pairing : []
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

    private static func installStep(_ tool: HostADEs.Tool) -> AddHostGuideInstruction {
        guard case .byLink(let page, _, _, _) = tool.setup else {
            return AddHostGuideInstruction(text: String(localized: "On that host, install \(tool.name)."))
        }
        return AddHostGuideInstruction(
            text: String(localized: "On that host, open this page in a browser, then download and install \(tool.name)."), command: page)
    }

    private static func pairingSteps(_ tool: HostADEs.Tool, system: HostOperatingSystem?) -> [AddHostGuideInstruction] {
        switch tool.setup {
        case .unknown:
            return [AddHostGuideInstruction(text: String(localized: "On that host, open \(tool.name) and connect it to Purrdr again."))]
        case .byPurrdr(let command):
            return [AddHostGuideInstruction(text: pasteInTerminal(system), command: command)]
        case .byLink(_, let program, let linuxProgram, let connect):
            let pair = "\(system == .linux ? linuxProgram : program) pair --mobile --address 127.0.0.1"
            return [
                // 用它自己的終端機:那裡一定有它的指令,一般終端機要另外設定才有。
                AddHostGuideInstruction(
                    text: String(localized: "On that host, open \(tool.name). In \(tool.name), open a new terminal, paste this line, then press Enter."),
                    command: pair),
                AddHostGuideInstruction(text: String(localized: "Copy the link that appears. It works like a password, so don’t share it.")),
                AddHostGuideInstruction(text: String(localized: "In the same window, paste this line, then press Enter."), command: connect),
                AddHostGuideInstruction(text: String(localized: "Paste the link you copied, then press Enter. The link stays hidden while you paste.")),
            ]
        }
    }
}

/// 主機頁 ADE 區的一列要顯示什麼、點了去哪裡。
struct ADERowContent: Equatable {
    var ade: ADEStatus
    var value: String
    var needsAttention: Bool
    var route: SettingsRoute

    init(_ ade: ADEStatus, overview: HostOverview) {
        // 連線上看到的比查到的新,由 `HostADEs` 併起來。
        let tool = HostADEs(reported: [ade], link: overview.adeLink).tools.first { $0.id == ade.id } ?? HostADEs.Tool(ade)
        let guide = ADEGuide(tool)
        self.ade = tool.status
        value = guide.value
        needsAttention = guide.needsAttention
        route = .ade(overview.host, ade.id)
        // Purrdr 代為安裝、啟動與更新的工具沒好或太舊時,進那一頁。
        guard tool.startsChats, case .host(let hostID) = overview.host else { return }
        if overview.herdrNeedsUpdate {
            value = String(localized: "Update Needed")
            needsAttention = true
            route = .herdrUpdate(hostID)
        } else if tool.status.state != .available {
            // 沒裝不是提醒:使用者可能只用別的工具。
            needsAttention = tool.status.state != .notInstalled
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
                HostRowLabel(verbatim: "Tool", detail: Text("Paired"), attention: false)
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
            if let overview = hosts.overview(for: host), let ade = (model?.content ?? .unavailable).ade(id, sources: overview.sources) {
                page(ade, ADEGuide(ade, system: model?.system, isCurrent: overview.sourcesAreCurrent))
            } else {
                SettingsPageUnavailable()
            }
        }
        .task(id: scenePhase == .active) {
            if scenePhase == .active { await model?.run() }
        }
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
        .pullToReload { await hosts.member(for: host).adeStatusModel()?.refresh() }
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

extension HostADEs.NextStep {
    /// 沒有能用的工具時主機的狀態(#1716):看下一步要設定哪一個;一個都沒裝時不點名。
    func connectedTitle(_ reason: HerdrUnreadiness) -> String {
        switch self {
        case .setUp(let tool) where !tool.startsChats:
            String(localized: "Connected · \(tool.name) Isn’t Connected Yet")
        case .choose(let tools) where tools.allSatisfy({ $0.status.state == .notInstalled }):
            String(localized: "Connected · No Agent Tool Yet")
        case .none, .setUp, .choose:
            reason.connectedTitle
        }
    }
}

/// 聊天列表裡「主機上還沒有能用的工具」的說法(空白狀態與提醒列共用)。清單還沒讀到(`next` 是 `nil`)時不下結論。
struct HostNotReadyText {
    var title: String
    var shortTitle: String

    init(_ next: HostADEs.NextStep?, reason: HerdrUnreadiness) {
        guard let next else {
            title = String(localized: "Connected")
            shortTitle = String(localized: "Checking…")
            return
        }
        title = next.connectedTitle(reason)
        shortTitle = switch next {
        case .setUp(let tool) where !tool.startsChats:
            String(localized: "\(tool.name) Isn’t Connected Yet")
        case .choose(let tools) where tools.allSatisfy({ $0.status.state == .notInstalled }):
            String(localized: "No Agent Tool Yet")
        case .none, .setUp, .choose:
            reason.shortTitle
        }
    }
}

/// 一個工具都沒裝(或裝了好幾個都不能用):請使用者選,每個地位相同。
struct ToolChoiceButtons: View {
    let tools: [HostADEs.Tool]
    let choose: (HostADEs.Tool) -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Pick the tool you want to use on this host. You can add the other one later.")
                .multilineTextAlignment(.center)
            ForEach(tools) { tool in
                Button { choose(tool) } label: {
                    Text(verbatim: tool.name)
                        .frame(maxWidth: .infinity)
                }
                .barSecondaryButton()
                .accessibilityIdentifier("toolChoice.\(tool.id)")
            }
        }
    }
}
