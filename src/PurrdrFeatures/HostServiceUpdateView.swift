import PurrdrDesign
import SwiftUI

/// 主機服務的更新說明(#198、P12):主機服務頁「怎麼更新」就地展開的內容,0.5.0 起執行 `purrdr-host-service update`,
/// 更舊的版本重跑一次一行安裝指令(就地更新、保留已配對的裝置,之後自動更新)。指令等寬、可選取拷貝,有拷貝按鈕;可以不再提示這個版本(低於最低版本時不行,不更新就不能用)。
/// 指令區塊與其他「要更新才能用」的地方共用 `HostServiceCommandRows`,更新提示只有這一個元件、一種說法。
struct HostServiceUpdateView: View {
    let hostName: String
    let instructions: HostServiceUpdateInstructions
    let dismissUpdate: () -> Void

    private var version: String { instructions.version }
    private var commands: HostServiceUpdateCommands { instructions.commands }

    var body: some View {
        HostServiceCommandRows(message: explanation, commands: commands, identifier: "hostServiceUpdate", keepsChildIdentifiers: true)
        Link(destination: PurrdrLinks.hostServiceGuide) {
            Label("Host Service Guide", systemImage: "book")
        }
        .foregroundStyle(.palette(.accentText))
        .accessibilityIdentifier("hostServiceUpdate.guide")
        if !instructions.isRequired {
            Button("Don’t Remind Me About This Version", action: dismissUpdate)
                .listAction()
                .accessibilityIdentifier("hostServiceUpdate.dismiss")
        }
    }

    private var explanation: String {
        if commands.canUpdateItself {
            String(localized: "Purrdr host service \(version) is ready for \(hostName). To update now, run this on the host:")
        } else {
            String(localized: "Purrdr host service \(version) is ready for \(hostName) (now \(commands.installedVersion)). Run the install command on the host once; after that it updates itself.")
        }
    }
}

/// 主機服務太舊、某個功能還不能用:一句動作說明加依已安裝版本的更新指令(可選取、可拷貝)。
/// 給新增聊天、變更頁這類「要更新才能用」的地方共用;`identifier` 區分各處的 accessibility id。
struct HostServiceCommandRows: View {
    /// 文字一律來自 `HostServiceUpdateHint`(D10)。
    let message: String
    let commands: HostServiceUpdateCommands
    let identifier: String
    /// 容器的識別碼是否保留各元素自己的識別碼(`.contain`);預設沿用整塊一個識別碼(既有呼叫端的 UI 測試找得到它)。
    var keepsChildIdentifiers = false

    var body: some View {
        if keepsChildIdentifiers {
            rows.accessibilityElement(children: .contain).accessibilityIdentifier(identifier)
        } else {
            rows.accessibilityIdentifier(identifier)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(verbatim: message) } icon: { Image(systemName: "arrow.down.circle") }
            command(String(localized: "macOS and Linux"), commands.posix, key: "posix")
            command(String(localized: "Windows (PowerShell)"), commands.windows, key: "windows")
        }
    }

    private func command(_ title: String, _ command: String, key: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .font(.subheadline)
                .foregroundStyle(.palette(.inkSecondary))
            Text(verbatim: command)
                .font(.purrdr(.command))
                .textSelection(.enabled)
                .accessibilityIdentifier("\(identifier).command.\(key)")
            Button("Copy Command", systemImage: "document.on.document") { Clipboard.copy(command) }
                .buttonStyle(.borderless)
                .listAction()
                .accessibilityIdentifier("\(identifier).copy.\(key)")
        }
    }
}
