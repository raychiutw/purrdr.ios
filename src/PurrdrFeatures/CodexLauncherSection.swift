import PurrdrCore
import SwiftUI

/// 主機首頁「進階」裡的「Codex 啟動器」列(行為規格 §4.2,ADR-0002:說明改什麼、可完整移除;#742、#796)。
/// 【未實測】說明文字照實標示。唯讀裝置不能在主機上寫東西,開關停用(已安裝的狀態仍會顯示)。
struct CodexLauncherRows: View {
    let model: CodexLauncherModel
    var isReadOnly = false

    var body: some View {
        Group {
            Toggle(isOn: Binding(
                get: { model.isOn },
                set: { on in Task { on ? await model.request() : await model.turnOff() } }
            )) {
                HStack {
                    Text("Codex Launcher")
                    if isBusy {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(!canChange || isReadOnly)
            .accessibilityIdentifier("settings.codexLauncher")
            if let message = model.message {
                ErrorLabel(message.text, area: "CodexLauncher", error: message.descriptor)
                    .font(.footnote)
                    .accessibilityIdentifier("settings.codexLauncher.message")
            }
            if model.state == .unsupported {
                Text("This host can’t use the Codex launcher.")
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("settings.codexLauncher.unsupported")
            }
            Text("Untested. Adds a small Codex launcher on the selected host so each Codex chat shows up correctly. Turning it off removes everything Purrdr added.")
                .font(.footnote)
                .foregroundStyle(.secondaryText)
        }
        .task { await model.load() }
    }

    private var isBusy: Bool {
        switch model.state {
        case .checking, .installing, .removing: true
        case .off, .confirming, .on, .unsupported, .unavailable: false
        }
    }

    private var canChange: Bool {
        switch model.state {
        case .off, .on: true
        case .checking, .confirming, .installing, .removing, .unsupported, .unavailable: false
        }
    }

}

extension View {
    /// 安裝 Codex 啟動器的同意:統一的「寫入主機設定」sheet(#1262);掛在進階頁整頁,不掛在列上。
    func codexLauncherConsent(_ model: CodexLauncherModel?) -> some View {
        writeHostConsent(
            .codexLauncher, isPresented: model?.isConfirmingInstall ?? false, idPrefix: "settings.codexLauncher.consent",
            agree: { model?.acceptInstall() }, cancel: { model?.cancelConsent() }
        )
    }
}
