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

    /// 每個共用案例的預期,一案一列。`preview` 是主機一併送的預覽狀態(案例檔不含,見 approval-preview-cases.json):
    /// `.found` 有內容可看、`.none` 是工具沒有參數、`nil` 不帶(畫面來源與讀不到的請求)。
    struct CompletenessCase: CustomTestStringConvertible, Sendable {
        var name: String
        var preview: HostServiceProtocol.StructuredReadingState?
        var reasons: [ApprovalWithholdingReason]
        var testDescription: String { name }
    }

    nonisolated static let completeness: [CompletenessCase] = [
        .init(name: "screen-command", preview: nil, reasons: []),
        .init(name: "screen-edit-with-summary", preview: nil, reasons: []),
        .init(name: "screen-codex-command", preview: nil, reasons: []),
        .init(name: "screen-note", preview: nil, reasons: []),
        .init(name: "screen-content-ends-with-ellipsis", preview: nil, reasons: []),
        .init(name: "screen-trust-question-is-everything", preview: nil, reasons: []),
        .init(name: "screen-details-offscreen", preview: nil, reasons: [.incompleteContent]),
        .init(name: "screen-no-details", preview: nil, reasons: [.unreadContent]),
        .init(name: "claude-command", preview: .found, reasons: []),
        .init(name: "claude-command-at-limit", preview: .found, reasons: []),
        .init(name: "claude-command-over-limit", preview: .found, reasons: [.incompleteContent]),
        .init(name: "claude-command-ends-with-ellipsis", preview: .found, reasons: []),
        .init(name: "claude-tool-without-arguments", preview: HostServiceProtocol.StructuredReadingState.none, reasons: []),
        .init(name: "claude-input-absent", preview: nil, reasons: [.unreadContent]),
        .init(name: "antigravity-command", preview: .found, reasons: []),
        .init(name: "antigravity-raw-over-limit", preview: .found, reasons: [.incompleteContent]),
        .init(name: "antigravity-input-absent", preview: nil, reasons: [.unreadContent]),
        .init(name: "codex-command", preview: .found, reasons: []),
        .init(name: "codex-patch", preview: .found, reasons: []),
        .init(name: "codex-patch-over-limit", preview: .found, reasons: [.incompleteContent]),
        .init(name: "codex-patch-unknown-shape", preview: .found, reasons: []),
        .init(name: "agent-source-tool-input", preview: .found, reasons: []),
        .init(name: "agent-source-text-ends-with-ellipsis", preview: .found, reasons: []),
        .init(name: "agent-source-text-over-limit", preview: .found, reasons: []),
        .init(name: "agent-source-nothing-asked", preview: nil, reasons: [.unreadContent]),
        .init(name: "screen-title-only", preview: nil, reasons: [.unreadContent]),
        .init(name: "screen-note-only", preview: nil, reasons: [.unreadContent]),
        .init(name: "screen-tip-lines-inside-command-are-kept", preview: nil, reasons: []),
        .init(name: "screen-blank-lines-inside-command-are-kept", preview: nil, reasons: []),
        .init(name: "screen-lines-before-the-first-dashed-line-are-kept", preview: nil, reasons: []),
        .init(name: "screen-indented-dashed-lines-are-content", preview: nil, reasons: []),
        .init(name: "screen-indented-separator-is-content", preview: nil, reasons: []),
        .init(name: "screen-separator-at-column-zero-inside-command", preview: nil, reasons: [.unreadContent]),
        .init(name: "screen-collapsed-by-the-agent", preview: nil, reasons: [.incompleteContent]),
        .init(name: "screen-diff-hidden-lines", preview: nil, reasons: [.incompleteContent]),
        .init(name: "screen-codex-multiline-command", preview: nil, reasons: []),
        .init(name: "screen-codex-collapsed-command", preview: nil, reasons: [.incompleteContent]),
        .init(name: "screen-codex-command-not-found", preview: nil, reasons: [.unreadContent]),
        .init(name: "screen-agy-real-long-command", preview: nil, reasons: [.incompleteContent]),
        .init(name: "screen-agy-real-multiline-command", preview: nil, reasons: [.incompleteContent]),
        .init(name: "screen-agy-real-collapsed-create", preview: nil, reasons: [.incompleteContent]),
        .init(name: "screen-agy-real-wrapped-create", preview: nil, reasons: []),
        .init(name: "screen-agy-real-short-command", preview: nil, reasons: []),
        .init(name: "screen-agy-real-short-edit", preview: nil, reasons: []),
        .init(name: "screen-agy-command-without-request-header", preview: nil, reasons: [.unreadContent]),
        .init(name: "screen-trust-text-inside-a-command", preview: nil, reasons: []),
        .init(name: "antigravity-command-empty-object", preview: nil, reasons: [.unreadContent]),
        .init(name: "claude-bash-without-command", preview: nil, reasons: [.unreadContent]),
        .init(name: "claude-bash-empty-command", preview: nil, reasons: [.unreadContent]),
        .init(name: "claude-write-empty-object", preview: nil, reasons: [.unreadContent]),
        .init(name: "codex-patch-empty-object", preview: nil, reasons: [.unreadContent]),
        .init(name: "agent-source-command-empty-object", preview: nil, reasons: [.unreadContent]),
        .init(name: "screen-codex-edit-with-only-a-reason", preview: nil, reasons: [.unreadContent]),
        .init(name: "screen-codex-edit-with-files", preview: nil, reasons: []),
        .init(name: "screen-trust-without-a-path", preview: nil, reasons: [.unreadContent]),
        .init(name: "screen-command-that-mentions-lines-is-not-collapsed", preview: nil, reasons: []),
        .init(name: "screen-collapse-marker-behind-a-border", preview: nil, reasons: [.incompleteContent]),
        .init(name: "claude-write-shows-only-the-path", preview: .found, reasons: []),
        .init(name: "claude-edit-shows-only-the-path", preview: .found, reasons: []),
    ]

    nonisolated private static func sharedCases() throws -> [String: [String: Any]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/approval-completeness-cases.json")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]])
        return Dictionary(uniqueKeysWithValues: cases.map { ($0["name"] as? String ?? "", $0) })
    }

    @Test("共用案例每一案都有明寫的預期")
    func completenessTableCoversCases() throws {
        #expect(Set(try Self.sharedCases().keys) == Set(Self.completeness.map(\.name)))
        #expect(Self.completeness.count == (try Self.sharedCases().count))
    }

    @Test("共用案例:看不到全部內容才收起放行,畫面欄位依摘要、內容、備註、問題的順序原樣顯示", arguments: completeness)
    func completenessCases(_ row: CompletenessCase) throws {
        let object = try #require(Self.sharedCases()[row.name])
        let source = object["source"] as? String
        var expected = try #require(object["expected"] as? [String: Any])
        expected["tool_name"] = "Tool"
        expected["tool_input_json"] = object["tool_input_json"] as? String ?? ""
        expected["options"] = [Any]()
        var permission = try JSONDecoder().decode(
            HostServiceProtocol.PermissionContent.self, from: JSONSerialization.data(withJSONObject: expected))
        permission.preview = row.preview.map { .init(state: $0, text: $0 == .found ? "preview" : nil) }
        let restriction = ApprovalRestriction(
            permission, source: source == "screen" ? .screen : source == "agent_source" ? .agentSource : nil,
            advertisesCompleteness: true)

        #expect(restriction.reasons == row.reasons)
        let details = expected["screen_details"] as? [String: String] ?? [:]
        #expect(ApprovalText.screenDetails(of: permission).map(\.text) == ["summary", "content", "note", "question"].compactMap { details[$0] })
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
