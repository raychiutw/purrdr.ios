import PurrdrAgentFeatures
import PurrdrCore
import SwiftUI

/// 既有主機改用中繼(#1331、purrdr.host#329、purrdr.host#ADR-0032):沿用 `RelaySetupView` 的設定碼引導,確認後由 `RelaySwitchModel` 切換;
/// 主機連不上或不支援時,同一個引導接著掃主機 `purrdr pair --wait` 顯示的 QR 重新配對。
struct RelaySwitchView: View {
    @Bindable var model: RelaySwitchModel
    /// 切換完成(使用者按「完成」)或重新配對存好後。
    let onFinished: () -> Void

    var body: some View {
        Group {
            if model.phase == .switched {
                switched
            } else {
                RelaySetupView(model: model.setup, onSaved: { _ in onFinished() }, confirmHostSet: { Task { await model.confirmHostSet() } })
                    .safeAreaInset(edge: .top) { notice }
                    .overlay { if model.phase == .checking { checking } }
            }
        }
        .onDisappear { model.finish() }
    }

    private var switched: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle") // iconColor:exempt 成功打勾
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Relay Mode is on. Purrdr now reaches this host through your relay. Your other connection methods are still saved.")
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("relaySwitch.done.message")
            Button("Done", action: onFinished)
                .primaryInlineButton()
                .accessibilityIdentifier("relaySwitch.done")
        }
        .padding(24)
        .frame(maxWidth: 560)
        .navigationTitle("Relay Mode")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        #endif
    }

    private var checking: some View {
        ProgressView("Checking your host…")
            .padding(20)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .accessibilityIdentifier("relaySwitch.checking")
    }

    @ViewBuilder
    private var notice: some View {
        switch model.phase {
        case .retry(.hostNotSet):
            banner(String(localized: "Your host isn’t set up yet. Run the command on your host and paste the setup code, then try again."), code: "hostNotSet")
        case .retry(.otherRoom):
            banner(String(localized: "Your host was set up with a different setup code. Paste the code shown here, then try again."), code: "otherRoom")
        case .saveFailed:
            banner(String(localized: "Purrdr couldn’t save the change, so nothing was switched. Choose a relay and try again."), code: "saveFailed")
        case .needsPairing:
            VStack(alignment: .leading, spacing: 6) {
                Text("Purrdr can’t switch this host automatically. On your host, run this command, then scan the QR code it shows:")
                Text(verbatim: RelaySwitchModel.pairCommand)
                    .font(.purrdr(.command))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("relaySwitch.pairCommand")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.tertiary)
        default:
            EmptyView()
        }
    }

    private func banner(_ message: String, code: String) -> some View {
        ErrorLabel(message, area: "RelaySwitch", error: ErrorDescriptor(category: "relay_switch", code: code))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("relaySwitch.\(code)")
    }
}
