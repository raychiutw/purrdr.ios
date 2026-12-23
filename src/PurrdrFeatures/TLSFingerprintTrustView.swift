import PurrdrCore
import SwiftUI

/// 手動配對時主機出示的 TLS 指紋說明(purrdr.ios#1569):解釋為什麼要確認、怎麼在主機上比對,指紋收在「詳細資訊」。
/// 主機編輯頁的確認畫面與新增主機引導共用。
struct TLSFingerprintTrustContent: View {
    let fingerprint: TLSKeyFingerprint
    /// accessibility identifier 前綴(`guide`、`hostTrust`…)。
    let idPrefix: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("This host uses its own certificate, which this device can’t check on its own. To make sure it’s your host, compare the TLS fingerprint below with the one on the host. Purrdr will then only accept this key.")
                .font(.body)
            InstructionView(
                instruction: AddHostGuideInstruction(
                    text: String(localized: "To compare, run this on that host and look at the TLS fingerprint:"),
                    command: "purrdr https status"))
            Text(verbatim: fingerprint.base64URL)
                .font(.purrdr(.identifier))
                .textSelection(.enabled)
                .accessibilityIdentifier("\(idPrefix).tlsFingerprint")
        }
    }
}

/// 主機編輯頁的 TLS 指紋確認畫面,比照 `HostTrustView`。
struct TLSFingerprintTrustView: View {
    let address: String
    let fingerprint: TLSKeyFingerprint
    let trust: () -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        Text("This is the first time Purrdr connects to \(address). Trust this host’s TLS key?")
                            .accessibilityIdentifier("hostTrust.tlsQuestion")
                    }
                    Section {
                        TLSFingerprintTrustContent(fingerprint: fingerprint, idPrefix: "hostTrust")
                    }
                }
                .listRow()
            }
            .appSheetList()
            .navigationTitle("Trust This Host’s TLS Key?")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                SheetCloseToolbar(identifier: "hostTrust.tlsCancel", action: cancel)
                ModalConfirmToolbar(title: "Trust", identifier: "hostTrust.tlsTrust", action: trust)
            }
        }
        .appSheet(detents: [.medium, .large])
        .interactiveDismissDisabled()
    }
}
