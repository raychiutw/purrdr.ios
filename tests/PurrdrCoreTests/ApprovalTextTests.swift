import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// 核准卡的文字(#762、spec #1401):預覽只讀主機排好的 `preview`(共用案例 approval-preview-cases.json),Claude 提供的選項叫什麼。
@Suite("核准卡文字")
struct ApprovalTextTests {
    @Test("預覽:讀主機的 preview——found 與 unknown 的備援顯示 text,none 與沒帶(舊版主機)是空,工作資料夾取 working_directory")
    func readsHostPreview() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/approval-preview-cases.json")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]])
        for object in cases {
            let expected = try #require(object["expected"] as? [String: Any])
            let preview = try JSONDecoder().decode(
                HostServiceProtocol.ApprovalPreview.self, from: JSONSerialization.data(withJSONObject: expected))
            let permission = HostServiceProtocol.PermissionContent(
                toolName: object["tool_name"] as? String ?? "", toolInputJson: object["tool_input_json"] as? String ?? "", options: [], preview: preview)
            let name = "\(object["name"] ?? "")"
            #expect(ApprovalText.preview(of: permission) == (expected["text"] as? String ?? ""), Comment(rawValue: name))
            #expect(ApprovalText.workingFolder(of: permission) == (expected["working_directory"] as? String).flatMap { $0.isEmpty ? nil : $0 }, Comment(rawValue: name))
        }
        #expect(cases.count > 30)
        let old = HostServiceProtocol.PermissionContent(toolName: "Bash", toolInputJson: #"{"command":"ls"}"#, options: [])
        #expect(ApprovalText.preview(of: old).isEmpty)
        #expect(ApprovalText.workingFolder(of: old) == nil)
    }

    @Test("共用案例:看不到全部內容才收起放行(其他來源有全文除外),畫面欄位依摘要、內容、備註、問題的順序原樣顯示")
    func completenessCases() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/approval-completeness-cases.json")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]])
        for object in cases {
            let name = Comment(rawValue: "\(object["name"] ?? "")")
            let source = object["source"] as? String
            var expected = try #require(object["expected"] as? [String: Any])
            expected["tool_name"] = "Tool"
            expected["tool_input_json"] = object["tool_input_json"] as? String ?? ""
            expected["options"] = [Any]()
            let permission = try JSONDecoder().decode(
                HostServiceProtocol.PermissionContent.self, from: JSONSerialization.data(withJSONObject: expected))
            let restriction = ApprovalRestriction(
                permission, source: source == "screen" ? .screen : source == "agent_source" ? .agentSource : nil,
                advertisesCompleteness: true)
            let completeness = expected["completeness"] as? String
            let expectedReasons: [ApprovalWithholdingReason] =
                switch completeness {
                case "complete": []
                case "missing": [.unreadContent]
                case "truncated" where source == "agent_source": []
                default: [.incompleteContent]
                }
            #expect(restriction.reasons == expectedReasons, name)
            let details = expected["screen_details"] as? [String: String] ?? [:]
            #expect(
                ApprovalText.screenDetails(of: permission).map(\.text)
                    == ["summary", "content", "note", "question"].compactMap { details[$0] }, name)
        }
        #expect(cases.count > 40)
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
