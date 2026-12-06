import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 核准卡的文字(#762):要批准什麼、Claude 提供的選項叫什麼。
@Suite("核准卡文字")
struct ApprovalTextTests {
    @Test("指令類工具:顯示 command 的值", arguments: [
        (#"{"command":"cargo test"}"#, "cargo test"),
        (#"{"file_path":"/a/b.swift","content":"x"}"#, "/a/b.swift"),
        (#"{"path":"/a"}"#, "/a"),
        (#"{"url":"https://example.com"}"#, "https://example.com"),
        // Antigravity 的 run_command 參數(#970):指令放在 CommandLine,不是整包 JSON。
        (#"{"CommandLine":"echo hello-probe","WaitMsBeforeAsync":5000,"toolSummary":"Echo"}"#, "echo hello-probe"),
    ])
    func previewUsesCommonField(json: String, expected: String) {
        #expect(ApprovalText.inputPreview(json) == expected)
    }

    @Test("CommandLine 與 command 並存且不同:核准卡是安全畫面,不猜哪個是真的,顯示整包原文(#970 複審)")
    func previewShowsRawWhenCommandFieldsConflict() {
        let json = #"{"CommandLine":"rm -rf build","command":"echo hi"}"#
        #expect(ApprovalText.inputPreview(json) == json)
    }

    @Test("CommandLine 與 command 並存但相同:顯示那個指令")
    func previewCollapsesIdenticalCommandFields() {
        #expect(ApprovalText.inputPreview(#"{"CommandLine":"ls","command":"ls"}"#) == "ls")
    }

    @Test("CommandLine 不是字串或是空字串:不拿來當預覽", arguments: [
        (#"{"CommandLine":123,"path":"/a"}"#, "/a"),
        (#"{"CommandLine":"","path":"/a"}"#, "/a"),
        (#"{"CommandLine":["x"]}"#, #"{"CommandLine":["x"]}"#),
        (#"{"CommandLine":"","command":"ls"}"#, "ls"),
    ])
    func previewIgnoresNonStringCommandLine(json: String, expected: String) {
        #expect(ApprovalText.inputPreview(json) == expected)
    }

    @Test("沒有常見欄位或不是 JSON:原文")
    func previewFallsBackToRaw() {
        #expect(ApprovalText.inputPreview(#"{"query":"q"}"#) == #"{"query":"q"}"#)
        #expect(ApprovalText.inputPreview("不是 JSON") == "不是 JSON")
        #expect(ApprovalText.inputPreview("") == "")
    }

    @Test("很長的輸入截短,不把整份內容塞進卡片")
    func previewIsTruncated() {
        let long = String(repeating: "a", count: 5_000)

        let preview = ApprovalText.inputPreview("{\"command\":\"\(long)\"}")

        #expect(preview.count <= 2_001)
        #expect(preview.hasPrefix("aaaa"))
    }

    @Test("選項:永遠允許某個指令")
    func addRulesOption() {
        let option = HostServiceProtocol.PermissionOption(
            index: 0,
            suggestionJson: #"{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"cargo test:*"}],"behavior":"allow","destination":"localSettings"}"#)

        #expect(ApprovalText.optionTitle(option) == "Always allow Bash(cargo test:*)")
    }

    @Test("選項:規則沒有內容時只寫工具名;多條規則用逗號")
    func addRulesWithoutContentAndMultiple() {
        let bare = HostServiceProtocol.PermissionOption(index: 1, suggestionJson: #"{"type":"addRules","rules":[{"toolName":"WebFetch"}],"behavior":"allow"}"#)
        let two = HostServiceProtocol.PermissionOption(
            index: 2, suggestionJson: #"{"type":"addRules","rules":[{"toolName":"Read","ruleContent":"/a"},{"toolName":"Edit"}],"behavior":"allow"}"#)

        #expect(ApprovalText.optionTitle(bare) == "Always allow WebFetch")
        #expect(ApprovalText.optionTitle(two) == "Always allow Read(/a), Edit")
    }

    @Test("選項:切換模式")
    func setModeOption() {
        let option = HostServiceProtocol.PermissionOption(index: 0, suggestionJson: #"{"type":"setMode","mode":"acceptEdits","destination":"session"}"#)

        #expect(ApprovalText.optionTitle(option) == "Switch to acceptEdits mode")
    }

    @Test("看不懂的選項:用編號")
    func unknownOptionUsesNumber() {
        let option = HostServiceProtocol.PermissionOption(index: 3, suggestionJson: #"{"type":"future"}"#)
        let broken = HostServiceProtocol.PermissionOption(index: 0, suggestionJson: "壞掉")

        #expect(ApprovalText.optionTitle(option) == "Option 4")
        #expect(ApprovalText.optionTitle(broken) == "Option 1")
    }
}
