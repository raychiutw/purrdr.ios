import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 主機服務代為更新 herdr 的內容(#1733):主機頁的更新頁、主機編輯頁與新增主機引導共用同一份。
struct HerdrRemoteUpdateContent: View {
    let model: HerdrRemoteUpdateModel
    @Environment(\.scenePhase) private var scenePhase

    private struct Run: Equatable {
        let isActive: Bool
        let request: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.status {
            case .checking:
                RowsSkeleton(identifier: "herdrUpdate.checking")
            case .unreadable:
                Button("Try Again") { Task { await model.refresh() } }
                    .buttonStyle(.borderless)
                    .listAction()
                    .accessibilityIdentifier("herdrUpdate.reload")
            case .unsupported:
                EmptyView()
            case .loaded(let situation):
                loaded(situation)
            }
            if let error = model.error {
                ErrorLabel(error.text, area: "HerdrUpdate", error: error.descriptor)
                    .accessibilityIdentifier("herdrUpdate.error")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // 只在前景輪詢;離開畫面不影響主機上的更新,回來重讀進度。
        .task(id: Run(isActive: scenePhase == .active, request: model.requestCount)) {
            if scenePhase == .active { await model.run() }
        }
    }

    @ViewBuilder
    private func loaded(_ situation: HerdrUpdateSituation) -> some View {
        versions(situation.check)
        progress(situation)
        if situation.needsRestart {
            note("The herdr that’s running is still the old version. Restart herdr on the host to switch to the new one. Restarting ends the agents and terminals inside it.")
                .accessibilityIdentifier("herdrUpdate.restart")
        }
        if situation.isReadOnly {
            note("This device can only look, so it can’t update herdr.")
                .accessibilityIdentifier("herdrUpdate.readOnly")
        }
        switch situation.action {
        case .none:
            EmptyView()
        case .update(let isRetry):
            note("Updating doesn’t end running agents and terminals. They stay on the old version until herdr restarts.")
                .accessibilityIdentifier("herdrUpdate.keepsRunning")
            Button(isRetry ? "Try Again" : "Update herdr") { Task { await model.update() } }
                .buttonStyle(.borderless)
                .listAction()
                .accessibilityIdentifier("herdrUpdate.update")
        case .manual(let method, let command):
            manual(method, command: command)
        }
    }

    @ViewBuilder
    private func versions(_ check: HerdrUpdateCheck) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let installed = check.installedVersion {
                Text("Version on this host: \(installed)")
            }
            if let running = check.runningVersion, running != check.installedVersion {
                Text("Running now: \(running)")
            }
            if let latest = check.latestVersion {
                Text("Newest version: \(latest)")
            }
            if check.latestVersion == nil || check.updateAvailable == nil {
                Text("Purrdr couldn’t check for a newer version, so it can’t tell whether this one is the newest.")
                    .foregroundStyle(.palette(.inkSecondary))
            } else if check.updateAvailable == false {
                Text("This is the newest version.")
                    .foregroundStyle(.palette(.inkSecondary))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("herdrUpdate.versions")
    }

    @ViewBuilder
    private func progress(_ situation: HerdrUpdateSituation) -> some View {
        if situation.isUnconfirmed {
            working("Purrdr didn’t get an answer. Checking what happened…")
        } else if situation.couldNotConfirm {
            note("Purrdr couldn’t confirm that herdr was updated. Check the versions above, then try again.")
                .accessibilityIdentifier("herdrUpdate.unconfirmed")
        }
        switch situation.progress.phase {
        case .idle:
            EmptyView()
        case .updating:
            if !situation.isUnconfirmed {
                working("Updating herdr…")
                note("You can leave this screen. It keeps going on the host.")
            }
        case .done:
            Label(
                situation.progress.fromVersion != nil && situation.progress.fromVersion == situation.progress.toVersion
                    ? "herdr was already the newest version." : "herdr was updated.",
                systemImage: "checkmark.circle")
                .keepsIconColor()
                .accessibilityIdentifier("herdrUpdate.done")
        case .failed(let failure, let detail, _):
            Text(verbatim: Self.message(failure))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("herdrUpdate.failure")
            if let detail {
                DisclosureGroup("Details") {
                    Text(verbatim: detail)
                        .font(.purrdr(.command))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("herdrUpdate.details")
            }
        }
    }

    @ViewBuilder
    private func manual(_ method: HerdrUpdateMethod, command: String?) -> some View {
        // 裝法看不出是另一種時,失敗訊息已經說明過。
        if method != .byPurrdr {
            Text(verbatim: Self.reason(method))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("herdrUpdate.reason")
        }
        if let command {
            if method != .sessionsMustStop {
                note("After updating, restart herdr to use the new version. Restarting ends the agents and terminals inside it.")
            }
            note("Paste this line into a terminal on the host:")
            Text(verbatim: command)
                .font(.purrdr(.command))
                .textSelection(.enabled)
                .accessibilityIdentifier("herdrUpdate.command")
            Button("Copy Command", systemImage: "document.on.document") { Clipboard.copy(command) }
                .buttonStyle(.borderless)
                .listAction()
                .accessibilityIdentifier("herdrUpdate.copy")
        }
    }

    private func working(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("herdrUpdate.progress")
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .foregroundStyle(.palette(.inkSecondary))
            .fixedSize(horizontal: false, vertical: true)
    }

    static func reason(_ method: HerdrUpdateMethod) -> String {
        switch method {
        case .byPurrdr: ""
        case .homebrew: String(localized: "herdr on this host was installed with Homebrew, so Purrdr doesn’t update it for you.")
        case .mise: String(localized: "herdr on this host was installed with mise, so Purrdr doesn’t update it for you.")
        case .nix: String(localized: "herdr on this host was installed with Nix, so Purrdr doesn’t update it for you.")
        case .needsPermission: String(localized: "Updating herdr on this host needs an administrator, so Purrdr can’t do it for you.")
        case .sessionsMustStop:
            String(localized: "The new version can’t work with the herdr that’s running. Quit herdr on the host first, then update it. Quitting ends the agents and terminals inside it.")
        case .notInstalled: String(localized: "herdr isn’t installed on this host.")
        case .unknown, .unrecognized:
            String(localized: "Purrdr couldn’t tell how herdr was installed. Update it on the host the same way you installed it.")
        }
    }

    static func message(_ failure: HerdrUpdateFailure) -> String {
        switch failure {
        case .network: String(localized: "The host couldn’t download the new version. Check that the host is online, then try again.")
        case .verification: String(localized: "The download didn’t arrive in one piece. Try again.")
        case .permission: String(localized: "The host didn’t allow the update. Do the step below on the host.")
        case .packageManager: String(localized: "herdr was installed another way. Do the step below on the host.")
        case .sessionsMustStop: String(localized: "Nothing was updated because herdr has to quit first.")
        case .notInstalled: String(localized: "herdr isn’t installed on this host.")
        case .timeout: String(localized: "It took too long. Try again.")
        case .other: String(localized: "Something went wrong on the host. The old herdr is still there. Try again.")
        }
    }
}
