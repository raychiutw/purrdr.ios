import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 帳號頁的中繼區塊(#1311):貼上 Cloudflare 權杖,Purrdr 把中繼放進你自己的 Cloudflare 帳號。
/// 狀態列(版本、權杖到期日、上次更新的裝置)是後台記的,沒有權杖的裝置也看得到。文字一步一句,不寫技術名詞。
struct RelayBindingSection: View {
    @Bindable var model: RelayBindingModel
    var expiry: RelayTokenExpiryModel?

    var body: some View {
        Section {
            expiryRows
            statusRows
            setupRows
        } header: {
            Text("Your Relay")
                .foregroundStyle(.secondaryText)
        }
        .accessibilityIdentifier("account.relayBinding")
    }

    @ViewBuilder
    private var expiryRows: some View {
        if let expiry {
            if expiry.tokenInvalid {
                Label("Your Cloudflare token no longer works. Create a new one to keep your relay working.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("account.relayBinding.tokenInvalid")
            } else if let reminder = expiry.reminder {
                Label(Self.text(for: reminder), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("account.relayBinding.expiryReminder")
            }
        }
    }

    @ViewBuilder
    private var statusRows: some View {
        if let binding = model.binding {
            LabeledContent("Relay version") { Text(verbatim: binding.relayVersion) }
                .accessibilityIdentifier("account.relayBinding.version")
            if binding.updateRequired {
                Label("Your relay needs an update.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("account.relayBinding.updateRequired")
            }
            LabeledContent("Token expires") {
                if let expiry = binding.latestTokenExpiry {
                    Text(expiry, format: .dateTime.year().month().day())
                } else {
                    Text("No expiry")
                }
            }
            .accessibilityIdentifier("account.relayBinding.expiry")
            if let name = model.updatedDeviceName {
                LabeledContent("Last updated by") { Text(verbatim: name) }
                    .accessibilityIdentifier("account.relayBinding.device")
            }
            if binding.sharedWithOtherMembers {
                Text("Another Purrdr member uses this Cloudflare account too.")
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
            }
        } else if model.loadFailed {
            Text("Couldn’t read the relay status. Pull down to try again.")
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("account.relayBinding.loadFailed")
        } else if model.hasLoaded {
            Text("Your relay isn’t set up yet.")
                .accessibilityIdentifier("account.relayBinding.notSet")
        }
    }

    @ViewBuilder
    private var setupRows: some View {
        Link(destination: CloudflareTokenLink.url) {
            Label("Create Token", systemImage: "key")
        }
        .accessibilityIdentifier("account.relayBinding.createToken")
        SecureField("Cloudflare token", text: $model.tokenInput)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityIdentifier("account.relayBinding.token")
        phaseRows
        Button {
            Task { await model.deploy() }
        } label: {
            if model.binding == nil { Text("Set Up Relay") } else { Text("Update Relay") }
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
        case .done(let outcome):
            VStack(alignment: .leading, spacing: 6) {
                Label(Self.text(for: outcome), systemImage: "checkmark.circle.fill")
                    .font(.headline)
            }
            .accessibilityElement(children: .combine)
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
        case .reporting: String(localized: "Saving to your Purrdr account…")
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
