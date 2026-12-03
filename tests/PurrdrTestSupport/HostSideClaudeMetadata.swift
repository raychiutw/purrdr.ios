import Foundation
import PurrdrCore

/// 測試替身扮演主機時,從 Claude Code 對話紀錄行算 header 中繼資料(真主機由主機服務算,app 只收 `conversation.*` 的結果)。
extension TranscriptMetadata {
    /// 依序看過 `lines`,較晚的值覆蓋較早的。只看 assistant 行;`<synthetic>` 模型或 `isApiErrorMessage`
    /// 的行(API 錯誤、限流、登入過期)永不設定模型與 context(#80)。本地指令 `/effort` 的輸出也會更新 effort。
    public static func latest(in lines: [String]) -> TranscriptMetadata {
        var metadata = TranscriptMetadata()
        for line in lines { metadata.update(with: line) }
        return metadata
    }

    /// 以一行更新。
    public mutating func update(with line: String) {
        guard let object = TranscriptJSON.object(line) else { return }
        switch object["type"] as? String {
        case "assistant":
            // 子 Agent(sidechain)的用量與模型不屬於這個對話。
            guard object["isSidechain"] as? Bool != true else { return }
            let message = object["message"] as? [String: Any] ?? [:]
            let model = message["model"] as? String
            guard model != "<synthetic>", object["isApiErrorMessage"] as? Bool != true else { return }
            if let model, !model.isEmpty { self.model = model }
            let usage = message["usage"] as? [String: Any] ?? [:]
            let counts = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].compactMap { usage[$0] as? Int }
            // 一個數字都沒有是 nil 而不是 0,否則合併時會蓋掉真值。
            if !counts.isEmpty { contextTokens = counts.reduce(0, +) }
            if let effort = object["effort"] as? String, effort.wholeMatch(of: /[a-z]{1,16}/) != nil { self.effort = effort }
        case "permission-mode":
            recordPermissionMode(object["permissionMode"])
        case "user":
            if object["isSidechain"] as? Bool != true { recordPermissionMode(object["permissionMode"]) }
            for case .note(let note) in HostSideClaudeTranscript.messages(in: line).flatMap(\.parts) {
                if let match = note.firstMatch(of: /Set effort level to ([a-z]{1,16})/) { effort = String(match.output.1) }
                if let model = Self.model(fromModelCommandOutput: note) { self.model = model }
            }
        default:
            break
        }
    }

    private mutating func recordPermissionMode(_ value: Any?) {
        guard let value = value as? String, AgentPermissionMode(transcriptValue: value) != nil else { return }
        permissionMode = value
    }

    /// `/model` 本地指令的輸出(註記，已去 ANSI):「Set model to X for this session only」「Set model to X and saved as…」
    /// 「Kept model as X」(行為規格 F5.7)。X 帶括號的 `claude-…` id 時取 id;不是這種輸出回 `nil`。
    static func model(fromModelCommandOutput note: String) -> String? {
        guard let match = note.firstMatch(of: /^(?:Set model to|Kept model as) (.+?)(?: for this session only.*| and saved as.*)?$/.dotMatchesNewlines()) else { return nil }
        let value = String(match.output.1).trimmingCharacters(in: .whitespaces)
        if let id = value.firstMatch(of: /\((claude-[A-Za-z0-9.\-\[\]]+)\)/) { return String(id.output.1) }
        return value.isEmpty ? nil : value
    }
}
