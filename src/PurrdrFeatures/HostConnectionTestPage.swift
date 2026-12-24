import PurrdrAgentFeatures
import SwiftUI

struct HostConnectionTestPage: View {
    let model: HostEditorModel
    @State private var scanning = false
    @Environment(\.pairingCodeScanSource) private var scanSource

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                content
                if model.worksOnSameNetworkOnly {
                    SameNetworkNotice()
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) { actions }
        .navigationTitle("Connect to Host")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(isPresented: $scanning, onDismiss: { Task { await model.scannerClosed() } }) {
            PairingCodeScannerView(source: scanSource) { model.applyScannedCode($0) }
                .interruptionTask()
        }
        .onDisappear { model.testPageClosed() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hostEditor.testPage")
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .awaitingApproval(let code):
            DeviceApprovalWaitingContent(code: code)
        case .confirmTLSFingerprint(let fingerprint):
            VStack(alignment: .leading, spacing: 16) {
                Text("This is the first time Purrdr connects to \(model.address). Trust this host’s TLS key?")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("hostTrust.tlsQuestion")
                TLSFingerprintTrustContent(fingerprint: fingerprint, idPrefix: "hostTrust")
                    .guideCard()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .failed(let message):
            ConnectionFailureView(
                message: message, diagnosis: model.failureDiagnosis, details: model.failureDetails,
                area: "HostConnectionTestPage", idPrefix: "hostEditor")
                .frame(maxWidth: .infinity, alignment: .leading)
        default:
            ProgressView()
                .controlSize(.large)
            Text("Connecting to \(model.address)…")
                .font(.headline)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("hostEditor.connecting")
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if case .failed = model.phase {
                if !model.failureNeedsNewCode {
                    Button("Try Again") { Task { await model.test() } }
                        .primaryInlineButton()
                        .accessibilityIdentifier("hostEditor.retry")
                } else if scanSource.isAvailable {
                    Button("Scan Again") { scanning = true }
                        .primaryInlineButton()
                        .accessibilityIdentifier("hostEditor.scanAgain")
                }
                Button("Back") { model.leaveTestPage() }
                    .barSecondaryButton()
                    .accessibilityIdentifier("hostEditor.testPage.back")
            } else if model.phase.isConfirmingTLSFingerprint {
                Button("Trust") { Task { await model.trustPresentedTLSFingerprint() } }
                    .primaryInlineButton()
                    .accessibilityIdentifier("hostTrust.tlsTrust")
                Button("Cancel") { model.leaveTestPage() }
                    .barSecondaryButton()
                    .accessibilityIdentifier("hostTrust.tlsCancel")
            } else {
                ConnectionCancelButton(identifier: "hostEditor.connectingCancel") { model.leaveTestPage() }
            }
        }
        .bottomActionBar()
    }
}
