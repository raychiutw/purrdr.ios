import PurrdrCore
import PurrdrHTTPS
import SwiftUI

/// 加入主機時的檢查、同意、代裝畫面(#778):列出會改什麼,同意一次就裝好;失敗與不能安裝都說明原因,進階資訊收起。
struct HostServiceInstallView: View {
    let model: HostServiceInstallModel
    let finish: () -> Void

    var body: some View {
        List {
            switch model.phase {
            case .checking:
                progress("Checking This Host…")
            case .needsConsent:
                consent
            case .installing:
                progress("Installing…")
            case .removing:
                progress("Removing…")
            case .alreadyInstalled, .installed, .removed:
                done
            case .declined:
                Section {
                    Text("Nothing was changed on this computer. Purrdr needs the helper to connect.")
                        .accessibilityIdentifier("hostServiceInstall.declined")
                    Button("Try Again") { Task { await model.check() } }
                        .listAction()
                        .accessibilityIdentifier("hostServiceInstall.declinedRetry")
                }
            case .failed(let failure):
                failed(failure)
            }
        }
        .appGroupedList()
        .navigationTitle("Set Up This Host")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await model.check() }
    }

    private func progress(_ title: LocalizedStringKey) -> some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                Text(title)
            }
            .accessibilityIdentifier("hostServiceInstall.progress")
        }
    }

    private var consent: some View {
        Group {
            Section {
                ForEach(model.changes, id: \.self) { change in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.title(of: change))
                        Text(Self.detail(of: change))
                            .font(.footnote)
                            .foregroundStyle(.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("hostServiceInstall.change.\(String(describing: change))")
                }
            } header: {
                Text("Purrdr will set up this computer:")
            } footer: {
                Text("You can remove everything later.")
            }
            if model.workingAgents > 0 {
                Section {
                    Label( // errorLabel:exempt 更新前的提醒,不是失敗
                        "Agents working now: \(model.workingAgents). Updating restarts the host service and may interrupt them.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .accessibilityIdentifier("hostServiceInstall.workingAgents")
                }
            }
            Section {
                Button("Agree and Install") { Task { await model.agree() } }
                    .listAction()
                    .accessibilityIdentifier("hostServiceInstall.agree")
                Button("Not Now", role: .cancel) { model.decline() }
                    .listAction()
                    .accessibilityIdentifier("hostServiceInstall.decline")
            }
        }
    }

    private var done: some View {
        Section {
            Label("This computer is ready.", systemImage: "checkmark.circle")
                .accessibilityIdentifier("hostServiceInstall.done")
            Button("Continue", action: finish)
                .listAction()
                .accessibilityIdentifier("hostServiceInstall.continue")
        }
    }

    private func failed(_ failure: HostServiceInstallFailure) -> some View {
        Group {
            Section {
                Text(Self.explanation(of: failure.problem))
                    .accessibilityIdentifier("hostServiceInstall.failure")
                Button("Try Again") { Task { await model.check() } }
                    .listAction()
                    .accessibilityIdentifier("hostServiceInstall.retry")
            }
            if !failure.detail.isEmpty {
                Section {
                    DisclosureGroup("Details") {
                        Text(verbatim: failure.detail)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                    }
                    .accessibilityIdentifier("hostServiceInstall.details")
                }
            }
        }
    }

    static func title(of change: HostServiceInstallChange) -> LocalizedStringKey {
        switch change {
        case .hostService: "Purrdr helper"
        case .autostart: "Start automatically"
        case .agentHooks: "Agent approvals"
        case .eventLog: "Chat history"
        }
    }

    static func detail(of change: HostServiceInstallChange) -> LocalizedStringKey {
        switch change {
        case .hostService: "A small app that lets your phone talk to your agents."
        case .autostart: "It starts by itself when you sign in to this computer."
        case .agentHooks: "Lets you approve Claude Code on your phone."
        case .eventLog: "Keeps a private copy of conversations on this computer."
        }
    }

    static func explanation(of problem: HostServiceInstallProblem) -> LocalizedStringKey {
        switch problem {
        case .consentRequired: "Your approval is needed first."
        case .autostartFailed: "Couldn’t make the helper start automatically."
        case .portTaken: "Another app is using the helper’s address."
        case .cannotWrite: "Couldn’t save files on this computer. Check its free space and permissions."
        case .unsupportedHost: "This computer can’t run the Purrdr helper."
        case .downloadFailed: "Couldn’t download the helper. Check this computer’s internet connection."
        case .other: "Something went wrong while setting up this computer."
        }
    }
}

/// 主機首頁開的安裝或更新頁:持有 model,父畫面重算也不會重建。
struct HostServiceInstallScreen: View {
    @State private var model: HostServiceInstallModel
    let finish: () -> Void

    init(installer: HostServiceInstaller, workingAgentCount: @escaping @Sendable () async -> Int = HostServiceInstallModel.noWorkingAgents, finish: @escaping () -> Void) {
        _model = State(initialValue: HostServiceInstallModel(installer: installer, workingAgentCount: workingAgentCount))
        self.finish = finish
    }

    var body: some View {
        HostServiceInstallView(model: model, finish: finish)
    }
}
