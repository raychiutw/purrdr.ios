import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

extension HerdrUnreadiness {
    /// 主機清單、主機頁與聊天列表同一句狀態(#1580):連得上,只差 herdr。
    var connectedTitle: String {
        switch self {
        case .notInstalled: String(localized: "Connected · herdr Not Installed")
        case .notRunning: String(localized: "Connected · herdr Isn’t Running")
        case .undetermined: String(localized: "Connected · herdr Isn’t Ready")
        }
    }

    /// 「ADE」列右側的值。
    var shortTitle: String {
        switch self {
        case .notInstalled: String(localized: "Not Installed")
        case .notRunning: String(localized: "Not Running")
        case .undetermined: String(localized: "Not Ready")
        }
    }
}

/// 協助準備 herdr 的內容(#1580):新增主機引導的「還差一步」與主機頁的 herdr 頁共用。呼叫端負責跑 `model.run()`。
struct HerdrSetupContent: View {
    @Bindable var model: HerdrSetupModel

    var body: some View {
        VStack(spacing: GuideMetrics.cardSpacing) {
            switch model.status {
            case .checking:
                ProgressView()
                    .controlSize(.large)
                    .padding(.top, 24)
                    .accessibilityIdentifier("herdrSetup.checking")
            case .notReady(let reason, let guide):
                notReady(reason, guide)
            case .ready(let suggestsAgent):
                VStack(alignment: .leading, spacing: 12) {
                    Label("herdr is ready.", systemImage: "checkmark.circle")
                        .keepsIconColor()
                        .accessibilityIdentifier("herdrSetup.ready")
                    if suggestsAgent {
                        Text(verbatim: HerdrSetupText.installAgent)
                            .accessibilityIdentifier("herdrSetup.installAgent")
                    }
                }
                .guideCard()
            }
            if let error = model.error {
                ErrorLabel(error.text, area: "HerdrSetup", error: error.descriptor)
                    .accessibilityIdentifier("herdrSetup.error")
            }
        }
    }

    @ViewBuilder
    private func notReady(_ reason: HerdrUnreadiness, _ guide: HerdrSetupGuide) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: HerdrSetupText.headline(reason))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("herdrSetup.headline")
            if reason == .notInstalled {
                Text("If you only have the herdr desktop app, do this step too.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("herdrSetup.desktopOnly")
            }
            switch guide {
            case .offer(let action):
                actionButton(action == .install ? "Help Me Install" : "Help Me Start It")
            case .working(let action):
                HStack(spacing: 10) {
                    ProgressView()
                    Text(action == .install ? "Installing herdr…" : "Starting herdr…")
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("herdrSetup.working")
                Text("You can leave this screen. It keeps going on the host.")
                    .foregroundStyle(.palette(.inkSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(let failure, _, let canRetry):
                Text(verbatim: HerdrSetupText.message(failure))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("herdrSetup.failure")
                if canRetry { actionButton("Try Again") }
            case .manual(let manual):
                Text(verbatim: HerdrSetupText.message(manual))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("herdrSetup.manual")
            }
        }
        .guideCard()
        if model.needsSystemChoice {
            HostSystemChoice(selection: $model.chosenSystem)
        }
        if !model.commands.isEmpty {
            InstructionSteps(steps: model.commands.map { HerdrSetupText.instruction($0, system: model.commandSystem) })
        }
        if case .failed(let failure, let detail, _) = guide {
            details(failure, detail: detail)
        }
        Text("This page continues by itself when herdr is ready.")
            .font(.footnote) // help:exempt 進度說明,不是功能說明
            .foregroundStyle(.palette(.inkSecondary))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionButton(_ title: LocalizedStringKey) -> some View {
        Button { Task { await model.setUp() } } label: { Text(title) }
            .primaryInlineButton()
            .accessibilityIdentifier("herdrSetup.primary")
    }

    /// 主機給的原因代號與原始輸出:進階資訊,預設收起。
    private func details(_ failure: HerdrSetupFailure, detail: String?) -> some View {
        DisclosureGroup("Details") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Reason: \(HerdrSetupText.code(failure))")
                if let detail {
                    Text(verbatim: detail)
                        .font(.purrdr(.command))
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
        .guideCard()
        .accessibilityIdentifier("herdrSetup.details")
    }
}

enum HerdrSetupText {
    static var installAgent: String {
        String(localized: "Next, on that host, install Claude Code or Codex and sign in.")
    }

    static func headline(_ reason: HerdrUnreadiness) -> String {
        switch reason {
        case .notInstalled: String(localized: "herdr isn’t installed on this host yet.")
        case .notRunning: String(localized: "herdr isn’t running on this host.")
        case .undetermined: String(localized: "herdr on this host isn’t ready yet.")
        }
    }

    static func message(_ failure: HerdrSetupFailure) -> String {
        switch failure {
        case .network: String(localized: "The host couldn’t download what it needs. Check that the host is online, then try again.")
        case .verification: String(localized: "The download didn’t arrive in one piece. Try again.")
        case .permission: String(localized: "The host didn’t allow it. Do the steps below on the host.")
        case .unsupportedSystem: String(localized: "Purrdr can’t install it on this kind of host. Do the steps below on the host.")
        case .startFailed: String(localized: "herdr is installed but didn’t start. Try again, or do the steps below on the host.")
        case .timeout: String(localized: "It took too long. Try again, or do the steps below on the host.")
        case .other: String(localized: "Something went wrong on the host. Try again, or do the steps below on the host.")
        }
    }

    static func message(_ manual: HerdrSetupManualReason) -> String {
        switch manual {
        case .hostServiceOutdated: String(localized: "Purrdr on this host is too old to do this for you. Do the steps below on the host.")
        case .readOnly: String(localized: "This device can only look. Do the steps below on the host.")
        case .undetermined: String(localized: "Purrdr couldn’t tell what’s missing. Do the steps below on the host.")
        }
    }

    /// 「詳細資訊」裡的原因代號(主機協定的字面值)。
    static func code(_ failure: HerdrSetupFailure) -> String {
        switch failure {
        case .network: "network"
        case .verification: "verification"
        case .permission: "permission"
        case .unsupportedSystem: "unsupported_system"
        case .startFailed: "start_failed"
        case .timeout: "timeout"
        case .other: "other"
        }
    }

    static func instruction(_ command: HerdrSetupCommand, system: HostOperatingSystem?) -> AddHostGuideInstruction {
        let text = switch command.step {
        case .install where system == .windows:
            String(localized: "On that host, open PowerShell, paste this line, then press Enter.")
        case .install: String(localized: "On that host, open Terminal, paste this line, then press Enter.")
        case .openNewWindow: String(localized: "When it finishes, open a new terminal window on that host.")
        case .start: String(localized: "Then type this on that host and press Enter.")
        }
        return AddHostGuideInstruction(text: text, command: command.text)
    }
}

/// 主機頁「ADE」列推入的頁(#1580):herdr 還沒好是協助準備,太舊是更新。進頁時決定一次,做完不換成另一種內容。
struct HerdrPage: View {
    let hosts: HostsModel
    let host: HostConfiguration
    let overview: HostOverview
    @State private var content: Content?
    @Environment(\.scenePhase) private var scenePhase

    private enum Content {
        case setup(HerdrSetupModel)
        case update
    }

    var body: some View {
        // 標題放在最外層:內容晚一步才決定,放在裡面大標題不會出現。
        page
            .navigationTitle(showsSetupTitle ? "Set Up herdr" : "Update herdr")
            .hidesCollapsedTitle()
    }

    private var version: String? {
        hosts.overview(for: .host(host.id))?.ades.purrdrManaged?.status.version
    }

    private var ades: ADEStatusModel? { hosts.member(for: .host(host.id)).adeStatusModel() }

    private var showsSetupTitle: Bool {
        switch content {
        case .setup: true
        case .update: false
        case nil: !overview.herdrNeedsUpdate
        }
    }

    @ViewBuilder
    private var page: some View {
        switch content {
        case nil:
            Color.clear.onAppear {
                let setup = overview.herdrNeedsUpdate ? nil : hosts.member(for: .host(host.id)).herdrSetupModel()
                content = setup.map(Content.setup) ?? .update
            }
        case .setup(let model):
            ScrollView {
                VStack(spacing: GuideMetrics.cardSpacing) {
                    if let version { ADEVersionText(version: version).frame(maxWidth: .infinity, alignment: .leading) }
                    HerdrSetupContent(model: model)
                }
                .frame(maxWidth: 560)
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            // 只在前景輪詢;離開畫面不影響主機上的安裝。
            .task(id: scenePhase == .active) {
                if scenePhase == .active { await model.run() }
            }
            // 裝好後版本要跟著出現。
            .task(id: scenePhase == .active) {
                if scenePhase == .active { await ades?.run() }
            }
            .accessibilityIdentifier("herdrSetup.page")
        case .update:
            HerdrUpdatePage(hosts: hosts, host: host, overview: overview)
        }
    }
}
