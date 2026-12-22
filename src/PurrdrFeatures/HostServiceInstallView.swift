import PurrdrCore
import PurrdrHTTPS
import SwiftUI

/// 加入主機時的檢查、同意、代裝畫面(#778):列出會改什麼,同意一次就裝好;失敗與不能安裝都說明原因,進階資訊收起。
struct HostServiceInstallView: View {
    let model: HostServiceInstallModel
    /// 主機的系統(不知道時 `nil`):代裝失敗時備用步驟的預設選擇。
    var system: HostOperatingSystem?
    let finish: () -> Void
    @State private var chosenSystem: HostOperatingSystem?

    var body: some View {
        List {
            Group {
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
                        Text("Nothing was changed on this host. Purrdr needs the helper to connect.")
                            .accessibilityIdentifier("hostServiceInstall.declined")
                        Button("Try Again") { Task { await model.check() } }
                            .listAction()
                            .accessibilityIdentifier("hostServiceInstall.declinedRetry")
                    }
                case .failed(let failure):
                    failed(failure)
                }
            }
            .listRowSurface()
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
                            .font(.footnote) // help:exempt 同意畫面列出會在主機上改動的項目
                            .foregroundStyle(.palette(.inkSecondary))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("hostServiceInstall.change.\(String(describing: change))")
                }
            } header: {
                Text("Purrdr will set up this host:")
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
            Label("This host is ready.", systemImage: "checkmark.circle")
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
            Section {
                HostInstallStepsView(
                    system: Binding(get: { chosenSystem ?? system ?? .macOS }, set: { chosenSystem = $0 }), connection: .openSSH
                )
                // 卡片直接放在清單頁面底上,改用清單列底才看得出來。
                .environment(\.guideCardSurface, .surfaceList)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } header: {
                Text("Or install it yourself")
                    .foregroundStyle(.palette(.inkSecondary))
            }
            if !failure.detail.isEmpty {
                Section {
                    DisclosureGroup("Details") {
                        Text(verbatim: failure.detail)
                            .font(.purrdr(.command))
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
        }
    }

    static func detail(of change: HostServiceInstallChange) -> LocalizedStringKey {
        switch change {
        case .hostService: "A small app that lets your phone talk to your agents."
        case .autostart: "It starts by itself when you sign in to this host."
        case .agentHooks: "Lets you approve Claude Code on your phone."
        }
    }

    static func explanation(of problem: HostServiceInstallProblem) -> LocalizedStringKey {
        switch problem {
        case .consentRequired: "Your approval is needed first."
        case .autostartFailed: "Couldn’t make the helper start automatically."
        case .portTaken: "Another app is using the helper’s address."
        case .cannotWrite: "Couldn’t save files on this host. Check its free space and permissions."
        case .unsupportedHost: "This host can’t run the Purrdr helper."
        case .downloadFailed: "Couldn’t download the helper. Check this host’s internet connection."
        case .other: "Something went wrong while setting up this host."
        }
    }
}

/// 主機首頁開的安裝或更新頁:持有 model,父畫面重算也不會重建。
struct HostServiceInstallScreen: View {
    @State private var model: HostServiceInstallModel
    let system: HostOperatingSystem?
    let finish: () -> Void

    init(installer: HostServiceInstaller, system: HostOperatingSystem? = nil, workingAgentCount: @escaping @Sendable () async -> Int = HostServiceInstallModel.noWorkingAgents, finish: @escaping () -> Void) {
        _model = State(initialValue: HostServiceInstallModel(installer: installer, workingAgentCount: workingAgentCount))
        self.system = system
        self.finish = finish
    }

    var body: some View {
        HostServiceInstallView(model: model, system: system, finish: finish)
    }
}
