import Foundation
import PurrdrCore
import Testing

/// 主機服務能力名稱(`welcome.features` 的字串)的單一來源(#1070):只寫在 `HostServiceFeature.capabilityName`。
@Suite("主機能力名稱單一來源")
struct HostCapabilityNameTests {
    @Test("名稱與主機服務宣告的字串一致")
    func names() {
        #expect(HostServiceFeature.terminalReplay.capabilityName == "terminal_replay")
        #expect(HostServiceFeature.pagedToolOutput.capabilityName == "paged_tool_output")
        #expect(HostServiceFeature.shellActivity.capabilityName == "shell_activity")
        #expect(HostServiceFeature.relayMode.capabilityName == "relay_mode")
        #expect(HostServiceFeature.codexPaneTitle.capabilityName == "codex_pane_title")
        #expect(HostServiceFeature.pushPreview.capabilityName == "push_preview")
        #expect(HostServiceFeature.pushShellDone.capabilityName == "push_shell_done")
    }

    /// 這些能力名稱不能再以字面值出現在程式裡,一律問 `capabilityName`。
    static let guarded: [String] = [
        "terminal_replay", "paged_tool_output", "shell_activity", "relay_mode", "codex_pane_title", "push_preview", "push_shell_done",
    ]

    /// 協定型別(codegen 產生)、單一來源本身,以及 Demo 主機(扮演主機端、必須自己宣告名稱字串)。
    static let allowedFiles: Set<String> = ["HostServiceProtocol.swift", "HostServiceFeature.swift", "DemoHostServiceTransport.swift"]

    @Test("src 裡沒有用字面值比對這些能力")
    func noLiteralCapabilityChecks() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let files: [URL] = FileManager.default.enumerator(at: root.appending(path: "src"), includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        var offenders: [String] = []
        for file in files where !Self.allowedFiles.contains(file.lastPathComponent) {
            let text = try String(contentsOf: file, encoding: .utf8)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, line) in lines.enumerated() {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                for name in Self.guarded where line.contains("\"\(name)\"") {
                    offenders.append("\(file.lastPathComponent):\(index + 1) \(name)")
                }
            }
        }
        #expect(offenders.isEmpty, "\(offenders)")
    }
}
