import Foundation
import PurrdrCore

/// Demo 主機上 Claude Code 的 slash 清單(#15),經主機服務的 `slash.list` 回應(#783)。
///
/// 內容是自己寫的範例:使用者層一個 skill 與一個指令;plugin `demo-kit` 以 `plugin.json` 宣告兩個巢狀 skill,
/// 另一個已安裝但停用的 `old-kit`(不列指令,只出現在 `disabled_plugins`)。
enum DemoSlashList {
    static func result(requestID: String, paneID: String? = nil) -> HostServiceProtocol.SlashListResult {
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
        return HostServiceProtocol.SlashListResult(requestId: requestID, commands: commands, disabledPlugins: ["old-kit"], truncated: false)
    }
}
