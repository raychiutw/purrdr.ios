import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 用中繼配對(#1045、#1046):掃 QR code、等已核准的裝置核准、完成或說明為什麼沒成功。
/// 文字一步一句、不寫技術名詞;沒成功時多一個「改用 HTTPS 或 SSH 配對」的出口。狀態與文案都在 `RelayPairingModel`／`RelayPairingProblem`。
struct RelayPairingView: View {
    @Bindable var model: RelayPairingModel
    /// 核准並存好之後:交給一般流程連線。
    let onSaved: (HostConfiguration) -> Void
    /// 掃描那一步的返回(回到上一步的引導畫面);沒給就沒有這顆鈕(單獨使用的配對畫面由系統返回處理)。
    var onBack: (() -> Void)?
    var cancelsOnDisappear = true
    @Environment(\.pairingCodeScanSource) private var scanSource
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                content
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) { actions }
        .navigationTitle("Pair with Relay Mode")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.phase == .approved)
        #endif
        .sheet(isPresented: $scanning) {
            PairingCodeScannerView(source: scanSource, fallback: .close) { model.scan($0) }
                .interruptionTask()
        }
        // 倒數只在 app 在前景、正在等核准時推進(進背景不寫狀態)。
        .task(id: scenePhase == .active && model.isWaitingForApproval) {
            if scenePhase == .active { await model.runCountdown() }
        }
        .onDisappear { if cancelsOnDisappear { model.cancel() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("relayPairing")
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            header(symbol: "qrcode.viewfinder", title: Text("Scan the QR code"))
            Text("Show the pairing QR code on your host, then scan it.")
                .multilineTextAlignment(.center)
        case .connecting:
            ProgressView()
                .controlSize(.large)
            Text("Connecting to your host…")
                .font(.headline)
                .accessibilityIdentifier("relayPairing.connecting")
        case .pending(let code, _):
            // 第一台裝置由主機終端機核准;主機上已有可核准的裝置時,那台裝置或終端機都行。
            DeviceApprovalWaitingContent(code: code, approver: .approvedDeviceOrHostTerminal)
            if let seconds = model.remainingSeconds {
                Text("Time left: \(RelayPairingModel.clockText(seconds: seconds))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.palette(.inkSecondary))
                    .accessibilityIdentifier("relayPairing.countdown")
            }
        case .approved:
            header(symbol: "checkmark.circle.fill", title: Text("You’re connected"))
            Text(verbatim: model.completionMessage)
                .multilineTextAlignment(.center)
        case .confirmingIdentityChange:
            header(symbol: "questionmark.circle", title: Text("This host looks different"))
            VStack(spacing: 6) {
                Text("Purrdr doesn’t recognize this as the host you set up before.")
                Text("If you just reinstalled the host, tap “Same Host” to continue.")
                Text("If you’re not sure, tap Cancel.")
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("relayPairing.confirmIdentity")
        case .problem(let problem):
            ErrorLabel(problem.headline, area: "RelayPairing", error: ErrorDescriptor(category: "relay_pairing", code: problem.recordCode))
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            VStack(spacing: 6) {
                ForEach(Array(problem.steps.enumerated()), id: \.offset) { _, step in
                    Text(verbatim: step)
                        .multilineTextAlignment(.center)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("relayPairing.problem")
        }
    }

    private func header(symbol: String, title: Text) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 44))
                .foregroundStyle(.palette(.ink))
                .accessibilityHidden(true)
            title
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 10) {
            switch model.phase {
            case .idle:
                Button {
                    scanning = true
                } label: {
                    Text("Scan QR Code")
                }
                .primaryInlineButton()
                .accessibilityIdentifier("relayPairing.scan")
                backButton
            case .connecting, .pending:
                // 等核准或連線中也能退出:中斷配對、回到上一步。
                ConnectionCancelButton(identifier: "relayPairing.backToSetup") {
                    model.cancel()
                    if let onBack { onBack() } else { model.reset() }
                }
            case .approved:
                Button {
                    if let host = model.savedHost { onSaved(host) }
                } label: {
                    Text("Done")
                }
                .primaryInlineButton()
                .accessibilityIdentifier("relayPairing.done")
            case .confirmingIdentityChange:
                // 同步呼叫(#1002):確認前什麼都不寫,取消回到掃描前。
                Button {
                    model.acceptIdentityChange()
                } label: {
                    Text("Same Host")
                }
                .primaryInlineButton()
                .accessibilityIdentifier("relayPairing.sameHost")
                Button {
                    model.declineIdentityChange()
                } label: {
                    Text("Cancel")
                }
                .barSecondaryButton()
                .accessibilityIdentifier("relayPairing.cancelIdentity")
            case .problem(let problem):
                if problem.canScanAgain {
                    Button {
                        model.reset()
                        scanning = true
                    } label: {
                        Text("Scan Again")
                    }
                    .primaryInlineButton()
                    .accessibilityIdentifier("relayPairing.scanAgain")
                    if problem.suggestsOtherMethods {
                        Button {
                            dismiss()
                        } label: {
                            Text("Pair with HTTPS or SSH")
                        }
                        .barSecondaryButton()
                        .accessibilityIdentifier("relayPairing.otherMethods")
                    }
                } else if problem.suggestsOtherMethods {
                    Button {
                        dismiss()
                    } label: {
                        Text("Pair with HTTPS or SSH")
                    }
                    .primaryInlineButton()
                    .accessibilityIdentifier("relayPairing.otherMethods")
                }
                // 任何問題畫面都有出口:回到掃描前(「改輸入配對碼」不能用中繼時,以前只剩一顆沒作用的鈕,卡死)。
                Button {
                    model.reset()
                } label: {
                    Text("Back")
                }
                .barSecondaryButton()
                .accessibilityIdentifier("relayPairing.back")
            }
        }
        .bottomActionBar()
    }

    /// 回到上一步的引導畫面(中斷配對);沒給 `onBack` 就不顯示。
    @ViewBuilder
    private var backButton: some View {
        if let onBack {
            Button {
                model.cancel()
                onBack()
            } label: {
                Text("Back")
            }
            .barSecondaryButton()
            .accessibilityIdentifier("relayPairing.backToSetup")
        }
    }
}
