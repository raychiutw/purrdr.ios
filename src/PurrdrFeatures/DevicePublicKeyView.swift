import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 這支裝置的公鑰(HIG 檢核 20.3):等寬、可選取拷貝，有拷貝與分享按鈕，並附各作業系統把它加到主機的指令。
struct DevicePublicKeyView: View {
    let publicKey: SSHPublicKey
    /// 要登入的使用者(說明「以誰的身分執行」)。
    let username: String

    var body: some View {
        List {
            Group {
                Section {
                    Text(verbatim: publicKey.openSSH)
                        .font(.purrdr(.codeBlock))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("deviceKey.publicKey")
                    Button("Copy Public Key", systemImage: "document.on.document") { Clipboard.copy(publicKey.openSSH) }
                        .listAction()
                        .accessibilityIdentifier("deviceKey.copy")
                    ShareLink(item: publicKey.openSSH) {
                        Label("Share Public Key", systemImage: "square.and.arrow.up")
                    }
                    .listAction()
                    .accessibilityIdentifier("deviceKey.share")
                } header: {
                    Text("Public Key")
                        .foregroundStyle(.palette(.inkSecondary))
                }

                Section {
                    Text(verbatim: publicKey.fingerprint.description)
                        .font(.purrdr(.codeBlock))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("deviceKey.fingerprint")
                } header: {
                    Text("Fingerprint")
                        .foregroundStyle(.palette(.inkSecondary))
                }

                ForEach(AuthorizedKeyCommand.Platform.allCases, id: \.self) { platform in
                    let command = AuthorizedKeyCommand.command(adding: publicKey, on: platform)
                    Section {
                        Text(verbatim: command)
                            .font(.purrdr(.command))
                            .textSelection(.enabled)
                            .accessibilityIdentifier("deviceKey.command.\(platform.identifier)")
                        Button("Copy Command", systemImage: "document.on.document") { Clipboard.copy(command) }
                            .listAction()
                            .accessibilityIdentifier("deviceKey.copyCommand.\(platform.identifier)")
                    } header: {
                        Text(platform.title)
                            .foregroundStyle(.palette(.inkSecondary))
                    } footer: { // help:exempt (c) 主機上的步驟
                        Text(platform.footer(username: username))
                            .foregroundStyle(.palette(.inkSecondary))
                    }
                }
            }
            .listRow()
        }
        .appGroupedList()
        .navigationTitle("This Device’s Key")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

extension AuthorizedKeyCommand.Platform {
    var identifier: String {
        switch self {
        case .macOSAndLinux: "macOSAndLinux"
        case .windows: "windows"
        case .windowsAdministrator: "windowsAdministrator"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .macOSAndLinux: "macOS and Linux"
        case .windows: "Windows"
        case .windowsAdministrator: "Windows Administrator Account"
        }
    }

    func footer(username: String) -> String {
        let user = username.isEmpty ? String(localized: "the account Purrdr signs in as") : username
        return switch self {
        case .macOSAndLinux:
            String(localized: "Run this in Terminal on the host, signed in as \(user). On a Mac, also turn on Remote Login in System Settings › General › Sharing.")
        case .windows:
            String(localized: "Run this in PowerShell on the host, signed in as \(user).")
        case .windowsAdministrator:
            String(localized: "If \(user) is an administrator account, run this instead, in PowerShell opened as administrator.")
        }
    }
}
