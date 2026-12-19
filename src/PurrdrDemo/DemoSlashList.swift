import Foundation
import PurrdrCore

/// Demo 主機上 Claude Code 的 slash 清單(#15),經主機服務的 `slash.list` 回應(#783)。
///
/// 內容是自己寫的範例:使用者層一個 skill 與一個指令;plugin `demo-kit` 以 `plugin.json` 宣告兩個巢狀 skill,
/// 另一個已安裝但停用的 `old-kit`(不列指令,只出現在 `disabled_plugins`)。
enum DemoSlashList {
    /// Demo 的 Codex(notes,`w3:p1`)。依 Agent 分開列時(`per_agent`)回它自己的 skill,觸發字元是 `$`。
    static let codexPaneID = "w3:p1"

    static func result(requestID: String, paneID: String? = nil, perAgent: Bool = false) -> HostServiceProtocol.SlashListResult {
        if perAgent, paneID == codexPaneID {
            return HostServiceProtocol.SlashListResult(
                requestId: requestID,
                commands: [
                    .init(name: "imagegen", summary: "Generate or edit raster images", source: "user", prefix: "$"),
                    .init(name: "release-notes", summary: "Draft release notes", source: "project", prefix: "$"),
                ],
                disabledPlugins: [], truncated: false, agent: "codex")
        }
        var commands: [HostServiceProtocol.SlashCommandEntry] = []
        if paneID != nil {
            commands.append(
                .init(name: "ship-checklist", argumentHint: "[version]", summary: "Run this project's pre-release checklist", source: "project"))
        }
        commands.append(.init(name: "standup", summary: "Summarize yesterday's work for standup", source: "user"))
        commands.append(.init(name: "weekly-summary", summary: "Summarize this week's commits", source: "user"))
        commands.append(
            .init(
                name: "demo-kit:changelog", argumentHint: "[version]", summary: "Update CHANGELOG.md for the current change",
                source: "plugin", plugin: "demo-kit"))
        commands.append(
            .init(
                name: "demo-kit:check-diff", summary: "Review the working tree diff before committing", source: "plugin",
                plugin: "demo-kit"))
        if paneID != nil {
            commands.append(
                .init(name: "fewer-permission-prompts", summary: "Allow read-only commands this session keeps asking about", source: "session"))
        }
        return HostServiceProtocol.SlashListResult(
            requestId: requestID, commands: commands, disabledPlugins: ["old-kit"], truncated: false, agent: perAgent ? "claude_code" : nil)
    }
}
