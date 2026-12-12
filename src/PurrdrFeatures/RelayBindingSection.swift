import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 帳號頁的中繼服務清單(#1311、#1329):每個 Cloudflare 帳號一筆,貼上權杖就把中繼放進那個帳號。
/// 清單與權杖只在這支手機,與會員登入無關;沒有權杖的項目只顯示狀態。文字一步一句,不寫技術名詞。
struct RelayBindingSection: View {
    @Bindable var model: RelayBindingModel
    /// 給了就在每個中繼服務多一列「用這個中繼服務」(中繼模式引導用,purrdr.ios#1330)。
    var onUse: ((RelayService) -> Void)?
    /// 正在確認「從這支手機移除」的帳號 ID。
    @State private var confirmingRemoval: String?
    var expiry: RelayTokenExpiryModel?

    var body: some View {
        Section {
            serviceRows
            workerDeletionRows
            setupRows
        } header: {
            Text("Relay Services")
                .foregroundStyle(.secondaryText)
        }
        .accessibilityIdentifier("account.relayBinding")
    }

    // MARK: - 清單

    @ViewBuilder
    private var serviceRows: some View {
        if model.services.isEmpty {
            Text("Your relay isn’t set up yet.")
                .accessibilityIdentifier("account.relayBinding.notSet")
        }
        ForEach(model.services) { service in
            serviceRows(for: service)
        }
    }

    @ViewBuilder
    private func serviceRows(for service: RelayService) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: URL(string: service.relayURL)?.host ?? service.relayURL)
                .font(.headline)
            LabeledContent("Relay version") { Text(verbatim: service.version) }
                .accessibilityIdentifier("account.relayBinding.version")
            tokenRows(for: service)
            if model.needsAppUpdate(for: service.accountID) {
                RelayWarningLabel("Your relay is newer than this version of Purrdr. Update Purrdr from the App Store.", systemImage: "exclamationmark.triangle.fill")
                    .accessibilityIdentifier("account.relayBinding.updateRequired")
            } else if model.isUpdateAvailable(for: service.accountID), !model.hasToken(accountID: service.accountID) {
                RelayWarningLabel("A newer relay is available. Paste this account’s Cloudflare token to update it.", systemImage: "arrow.up.circle")
                    .accessibilityIdentifier("account.relayBinding.updateAvailable")
            }
            actionRows(for: service)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account.relayBinding.service.\(service.accountID)")
    }

    @ViewBuilder
    private func tokenRows(for service: RelayService) -> some View {
        if model.hasToken(accountID: service.accountID) {
            if let expiry, expiry.isTokenInvalid(accountID: service.accountID) {
                RelayWarningLabel("Your Cloudflare token no longer works. Create a new one to keep your relay working.", systemImage: "exclamationmark.triangle.fill")
                    .accessibilityIdentifier("account.relayBinding.tokenInvalid")
            } else if let expiry, let reminder = expiry.reminder(for: service.accountID) {
                RelayWarningLabel(Self.text(for: reminder), systemImage: "exclamationmark.triangle.fill")
                    .accessibilityIdentifier("account.relayBinding.expiryReminder")
            }
            LabeledContent("Token expires") {
                if let expiresAt = service.tokenExpiresAt {
                    Text(expiresAt, format: .dateTime.year().month().day())
                } else {
                    Text("No expiry")
                }
            }
            .accessibilityIdentifier("account.relayBinding.expiry")
        } else {
            LabeledContent("Token") { Text("Not on this device") }
                .accessibilityIdentifier("account.relayBinding.noToken")
        }
    }

    /// 移除只刪這支手機的權杖與項目(先展開確認);刪除 Worker 另外要求、需要該帳號的權杖。
    @ViewBuilder
    private func actionRows(for service: RelayService) -> some View {
        if let onUse {
            Button("Use This Relay") { onUse(service) }
                .primaryInlineButton()
                .disabled(model.isDeploying)
                .accessibilityIdentifier("account.relayBinding.use")
        }
        if model.hasToken(accountID: service.accountID), !model.needsAppUpdate(for: service.accountID) {
            Button("Update Relay") { Task { await model.update(accountID: service.accountID) } }
                .listAction()
                .disabled(model.isDeploying)
                .accessibilityIdentifier("account.relayBinding.update")
        }
        if confirmingRemoval == service.accountID {
            VStack(alignment: .leading, spacing: 8) {
                Text("Remove this relay from this device? The token saved here is deleted. The relay in Cloudflare and your other devices aren’t affected.")
                Button("Remove", role: .destructive) {
                    confirmingRemoval = nil
                    Task { await model.remove(accountID: service.accountID) }
                }
                .destructiveListAction()
                .accessibilityIdentifier("account.relayBinding.remove.confirm")
                Button("Cancel", role: .cancel) { confirmingRemoval = nil }
                    .listAction()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("account.relayBinding.remove.confirmation")
        } else {
            Button("Remove from This Device", role: .destructive) { confirmingRemoval = service.accountID }
                .destructiveListAction()
                .disabled(model.isDeploying)
                .accessibilityIdentifier("account.relayBinding.remove")
        }
        if model.hasToken(accountID: service.accountID) {
            Button("Delete Relay from Cloudflare", role: .destructive) { model.requestWorkerDeletion(accountID: service.accountID) }
                .destructiveListAction()
                .disabled(model.isDeploying)
                .accessibilityIdentifier("account.relayBinding.deleteWorker")
        }
    }

    /// 明確刪除 Worker 前(#1329):列出這支手機上用它的主機,並提醒其他手機的主機也可能在用。
    @ViewBuilder
    private var workerDeletionRows: some View {
        if let prompt = model.workerDeletionPrompt {
            VStack(alignment: .leading, spacing: 8) {
                Text("Delete this relay from Cloudflare?")
                    .font(.headline)
                if !prompt.hostNames.isEmpty {
                    Text("Hosts on this device that use a relay:")
                    ForEach(prompt.hostNames, id: \.self) { name in
                        Text(verbatim: "• \(name)")
                    }
                }
                Text("Hosts on your other devices may use it too. They can’t connect through it any more.")
                Button("Delete Relay", role: .destructive) { Task { await model.confirmWorkerDeletion() } }
                    .destructiveListAction()
                    .accessibilityIdentifier("account.relayBinding.deleteWorker.confirm")
                Button("Cancel", role: .cancel) { model.cancelWorkerDeletion() }
                    .listAction()
                    .accessibilityIdentifier("account.relayBinding.deleteWorker.cancel")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("account.relayBinding.deleteWorker.confirmation")
        }
    }

    // MARK: - 新增或換新權杖

    @ViewBuilder
    private var setupRows: some View {
        Link(destination: CloudflareTokenLink.url) {
            Label("Create Token", systemImage: "key")
        }
        .accessibilityIdentifier("account.relayBinding.createToken")
        SecureField("Cloudflare token", text: $model.tokenInput)
            .tokenInput()
            .inputFieldTint()
            .autocorrectionDisabled()
            .accessibilityIdentifier("account.relayBinding.token")
        phaseRows
        Button {
            Task { await model.deploy() }
        } label: {
            if model.services.isEmpty { Text("Set Up Relay") } else { Text("Add Relay or Replace Token") }
        }
        .listAction()
        .disabled(!model.canDeploy)
        .accessibilityIdentifier("account.relayBinding.deploy")
    }

    @ViewBuilder
    private var phaseRows: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .deploying(let step):
            HStack(spacing: 12) {
                ProgressView()
                Text(verbatim: Self.text(for: step))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("account.relayBinding.working")
        case .chooseAccount(let accounts):
            VStack(alignment: .leading, spacing: 6) {
                Text("Choose a Cloudflare account")
                    .font(.headline)
                ForEach(accounts) { account in
                    Button {
                        Task { await model.deploy(accountID: account.id) }
                    } label: {
                        Text(verbatim: account.name)
                    }
                    .listAction()
                }
            }
            .accessibilityIdentifier("account.relayBinding.chooseAccount")
        case .removed:
            VStack(alignment: .leading, spacing: 6) {
                Label("The relay was removed from this device", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                Text("Revoke the Cloudflare token you made for Purrdr in your Cloudflare account so it can’t be used any more.")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("account.relayBinding.removed")
        case .workerDeleted:
            VStack(alignment: .leading, spacing: 6) {
                Label("The relay was deleted from Cloudflare", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                Text("Revoke the Cloudflare token you made for Purrdr in your Cloudflare account so it can’t be used any more.")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("account.relayBinding.workerDeleted")
        case .done(let outcome):
            Label(Self.text(for: outcome), systemImage: "checkmark.circle.fill")
                .font(.headline)
                .accessibilityIdentifier("account.relayBinding.done")
        case .problem(let problem):
            VStack(alignment: .leading, spacing: 6) {
                ErrorLabel(problem.headline, area: "RelayBinding", error: ErrorDescriptor(category: "relay_binding", code: problem.recordCode))
                    .font(.headline)
                ForEach(Array(problem.steps.enumerated()), id: \.offset) { _, step in
                    Text(verbatim: step)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("account.relayBinding.problem")
        }
    }

    private static func text(for reminder: RelayTokenExpiryReminder.Status) -> String {
        switch reminder {
        case .expired: String(localized: "Your Cloudflare token has expired. Create a new one to keep your relay working.")
        case .upcoming(let daysLeft, _) where daysLeft <= 0: String(localized: "Your Cloudflare token expires today. Create a new one to keep your relay working.")
        case .upcoming(let daysLeft, _) where daysLeft == 1: String(localized: "Your Cloudflare token expires tomorrow. Create a new one to keep your relay working.")
        case .upcoming(let daysLeft, _): String(localized: "Your Cloudflare token expires in \(daysLeft) days. Create a new one to keep your relay working.")
        }
    }

    private static func text(for step: RelayDeployStep) -> String {
        switch step {
        case .checkingToken: String(localized: "Checking the token…")
        case .findingAccount: String(localized: "Finding your Cloudflare account…")
        case .preparingAddress: String(localized: "Preparing the relay address…")
        case .uploading: String(localized: "Setting up the relay…")
        case .publishing: String(localized: "Turning the relay on…")
        }
    }

    private static func text(for outcome: RelayDeployment.Outcome) -> String {
        switch outcome {
        case .deployed: String(localized: "Your relay is ready")
        case .alreadyCurrent: String(localized: "Your relay is already up to date")
        case .newerDeployed: String(localized: "Your relay is newer than this version of Purrdr. Update Purrdr from the App Store.")
        }
    }
}

private extension View {
    /// 權杖欄:不自動大寫(macOS 沒有這個修飾器)。
    func tokenInput() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}

/// 設定的「中繼服務」頁(purrdr.host#329):不需要登入,管理這支手機上的中繼服務(部署、更新、移除、刪除 Worker)。
struct RelayServicesSettingsPage: View {
    @Bindable var model: RelayBindingModel
    var expiry: RelayTokenExpiryModel?
    /// 各主機的中繼用量與免費額度提醒(purrdr.ios#1332);沒給就不顯示。
    @State private var usage: RelayUsageModel?

    init(model: RelayBindingModel, expiry: RelayTokenExpiryModel? = nil, usage: @autoclosure () -> RelayUsageModel? = nil) {
        self.model = model
        self.expiry = expiry
        _usage = State(wrappedValue: usage())
    }

    var body: some View {
        List {
            if let usage { RelayUsageSection(model: usage) }
            RelayBindingSection(model: model, expiry: expiry)
        }
        .task { await usage?.load() }
        .refreshable { await usage?.load() }
        .navigationTitle("Relay Services")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .accessibilityIdentifier("settings.relayServices")
    }
}

/// 警示列:文字用主要色,警告色只上在圖示(DESIGN.md「橙色警示」)。
private struct RelayWarningLabel: View {
    let text: String
    let systemImage: String

    init(_ text: String, systemImage: String) {
        self.text = text
        self.systemImage = systemImage
    }

    var body: some View {
        Label {
            Text(LocalizedStringKey(text))
        } icon: {
            Image(systemName: systemImage).foregroundStyle(AccessibleColors.planUsageLow.color)
        }
    }
}
