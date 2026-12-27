import Foundation
import PurrdrCore

/// 測試替身扮演主機時用的 Claude Code 對話紀錄(JSONL)解析(行為規格 §4.1)。
///
/// app 不解析對話紀錄(ADR-0024、#819):真主機由主機服務算好已解析的訊息再經 `conversation.*` 送來。
/// 這份只讓測試用錄製的 fixture 行(與改過的行)扮演主機;與主機服務的一致性由共用案例
/// (`vendor/purrdr-host/protocol/claude-transcript-cases.json`,`JournalMessageDecoderTests`)守住。不在任何出貨的 target 裡。
///
/// 一行一個 JSON 物件;entry 層 camelCase、content block snake_case。只有 `type` 為 `user`、`assistant`
/// 的行(加上排隊中 prompt 的 `queued_command` attachment)會產生訊息，其他 type(`api-request-blob`、
/// `system`、`attachment`…)一律忽略——`api-request-blob` 也帶 `message`,不能只看有沒有 `message`。
/// 對話紀錄是 Claude Code 的內部檔案，不是公開 API。
public enum HostSideClaudeTranscript {
    /// 依序整批解析(主機服務 `claude_transcript::parse_lines`,purrdr.host#213、#201;共用案例的語意)。
    ///
    /// 與逐行 `messages(in:)` 的差別:
    /// - 只留目前的分支(`HostSideClaudeBranch.currentBranchMask`):rewind、編輯 prompt、重新生成留下的舊分支丟掉。
    /// - App 上傳的圖是兩筆紀錄:帶圖的 human prompt,與緊接的 `isMeta` `[Image: source: <路徑>]` 註記(`promptId` 相同,
    ///   沒有就以 `parentUuid` 串回)。註記的路徑併回那則 prompt、放在圖片片段之前;對不到 prompt 的註記丟掉。
    public static func messages(inBatch lines: [String]) -> [TranscriptMessage] {
        let onCurrentBranch = HostSideClaudeBranch.currentBranchMask(lines)
        var parsed: [TranscriptMessage] = []
        var open: OpenImagePrompt?
        for (index, line) in lines.enumerated() where onCurrentBranch[index] {
            if line.contains("[Image: source: "), let note = imageSourceNote(line) {
                if var prompt = open, prompt.accepts(note) {
                    prompt.absorbedUUIDs.append(note.uuid)
                    open = prompt
                    var message = parsed[prompt.position]
                    let at = message.parts.firstIndex { if case .images = $0 { true } else { false } } ?? message.parts.endIndex
                    message.parts.insert(contentsOf: note.paths.map { .text("[Image: source: \($0)]") }, at: at)
                    parsed[prompt.position] = message
                }
                continue
            }
            let produced = messages(in: line)
            if line.contains("\"image\"") {
                open = nil
                if let message = produced.first, message.role == .user,
                   message.parts.contains(where: { if case .images = $0 { true } else { false } }),
                   let object = TranscriptJSON.object(line), object["isMeta"] as? Bool != true {
                    open = OpenImagePrompt(
                        position: parsed.count,
                        promptID: (object["promptId"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                        absorbedUUIDs: [message.id]
                    )
                }
            }
            parsed += produced
        }
        return withDelegationResults(parsed)
    }

    /// 還在等來源註記的 prompt。
    private struct OpenImagePrompt {
        var position: Int
        var promptID: String?
        /// prompt 自己與已併入的註記的 uuid(沒有 promptId 時,下一筆註記以 parentUuid 接在其中之一後面)。
        var absorbedUUIDs: [String]

        func accepts(_ note: ImageSourceNote) -> Bool {
            switch (promptID, note.promptID) {
            case (let own?, let theirs?): own == theirs
            case (_, nil): note.parentUUID.map(absorbedUUIDs.contains) ?? false
            case (nil, .some): false
            }
        }
    }

    /// `isMeta` 的 `[Image: source: <路徑>]` 紀錄。
    private struct ImageSourceNote {
        var uuid: String
        var promptID: String?
        var parentUUID: String?
        var paths: [String]
    }

    private static func imageSourceNote(_ line: String) -> ImageSourceNote? {
        guard let object = TranscriptJSON.object(line), object["type"] as? String == "user",
              object["isMeta"] as? Bool == true, object["sourceToolUseID"] == nil else { return nil }
        let texts = texts(in: object)
        var paths: [String] = []
        for text in texts {
            guard let path = imageSource(text) else { break }
            paths.append(path)
        }
        guard !paths.isEmpty, paths.count == texts.count else { return nil }
        return ImageSourceNote(
            uuid: object["uuid"] as? String ?? "",
            promptID: (object["promptId"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            parentUUID: object["parentUuid"] as? String,
            paths: paths
        )
    }

    /// `[Image: source: <絕對路徑>]` 的路徑(`/…`、`C:\…`、`C:/…`)。
    private static func imageSource(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("[Image: source: "), trimmed.hasSuffix("]") else { return nil }
        let path = String(trimmed.dropFirst("[Image: source: ".count).dropLast())
        let characters = Array(path.prefix(3))
        let isDrivePath = characters.count == 3 && characters[0].isASCII && characters[0].isLetter  // index:exempt 同一行先檢查 count == 3
            && characters[1] == ":" && (characters[2] == "\\" || characters[2] == "/")  // index:exempt 上一行先檢查 count == 3
        return path.hasPrefix("/") || isDrivePath ? path : nil
    }

    /// 解析一行。看不懂的行(通常是被截斷的尾行)回傳空陣列。
    public static func messages(in line: String) -> [TranscriptMessage] {
        guard let object = TranscriptJSON.object(line) else { return [] }
        let id = (object["uuid"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? stableID(of: line)
        let isSidechain = object["isSidechain"] as? Bool ?? false
        let date = (object["timestamp"] as? String).flatMap(TranscriptJSON.date)
        switch object["type"] as? String {
        case "assistant":
            var parts = assistantParts(object)
            if isNoResponseRequested(object, parts: parts) { return [] }
            var role = TranscriptMessage.Role.assistant
            if object["isApiErrorMessage"] as? Bool == true {
                // API 錯誤、用量上限是 Claude 的說明，不是 Agent 的回覆:原文留著，改成系統註記。
                parts = parts.map { if case .text(let text) = $0 { .note(text) } else { $0 } }
                role = .system
            }
            guard !parts.isEmpty else { return [] }
            return [TranscriptMessage(id: id, role: role, date: date, isSidechain: isSidechain, parts: parts)]
        case "user":
            let parts = isHarness(object) ? harnessParts(object) : userParts(object)
            guard !parts.isEmpty else { return [] }
            let role: TranscriptMessage.Role = parts.allSatisfy(\.isNoteOrSkill) ? .system : .user
            return [TranscriptMessage(id: id, role: role, date: date, isSidechain: isSidechain, parts: parts)]
        case "attachment":
            guard let message = queuedPrompt(object, id: id, date: date, isSidechain: isSidechain) else { return [] }
            return [message]
        default:
            return []
        }
    }

    // MARK: - assistant

    /// `<synthetic>` 模型寫的「No response requested.」:沒有內容，不顯示。
    private static func isNoResponseRequested(_ object: [String: Any], parts: [TranscriptPart]) -> Bool {
        guard (object["message"] as? [String: Any])?["model"] as? String == "<synthetic>",
              parts.count == 1, case .text(let text) = parts[0] else { return false }  // index:exempt 同一行先檢查 count == 1
        return text.trimmingCharacters(in: .whitespacesAndNewlines) == "No response requested."
    }

    private static func assistantParts(_ object: [String: Any]) -> [TranscriptPart] {
        let message = object["message"] as? [String: Any]
        if let text = message?["content"] as? String {
            return text.hasNoVisibleText ? [] : [.text(text)]
        }
        let blocks = message?["content"] as? [[String: Any]] ?? []
        return blocks.compactMap { block -> TranscriptPart? in
            switch block["type"] as? String {
            case "text":
                guard let text = block["text"] as? String, !text.hasNoVisibleText else { return nil }
                return .text(text)
            case "thinking":
                // 新版 Claude Code 的 thinking 只留簽章、內容是空字串:隱藏。
                guard let text = block["thinking"] as? String, !text.isBlank else { return nil }
                return .thinking(text)
            case "tool_use":
                let name = block["name"] as? String ?? ""
                let input = block["input"] as? [String: Any] ?? [:]
                if name == "Skill", let skill = input["skill"] as? String, !skill.isEmpty {
                    return .skill(name: skill)
                }
                if let delegation = delegationCall(name: name, id: block["id"] as? String, input: input) {
                    return .delegation(delegation)
                }
                return .toolCall(id: block["id"] as? String, name: name, input: inputPreview(input), path: filePath(in: input))
            default:
                return nil
            }
        }
    }

    /// 工具輸入的扁平化預覽：常見欄位直接取值，其他列成 `key: value`。最多 2,000 字。
    static func inputPreview(_ input: [String: Any]) -> String {
        for key in ["command", "file_path", "notebook_path", "path", "pattern", "url", "query", "description", "prompt"] {
            if let value = input[key] as? String, !value.isEmpty { return value.truncated(to: 2000) }
        }
        let lines = input.keys.sorted().map { key in "\(key): \(flatten(input[key]))" }
        return lines.joined(separator: "\n").truncated(to: 2000)
    }

    private static func flatten(_ value: Any?) -> String {
        switch value {
        case let text as String: text
        case let number as NSNumber: number.stringValue
        case let value?:
            (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]))
                .map { String(decoding: $0, as: UTF8.self) } ?? ""
        case nil: ""
        }
    }

    static func filePath(in input: [String: Any]) -> String? {
        for key in ["file_path", "notebook_path", "path"] {
            if let value = input[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }

    // MARK: - user

    /// Harness 行(使用者沒打的):`isMeta`、`isCompactSummary`、`promptSource:"system"`、`origin.kind` 不是 `human`。
    private static func isHarness(_ object: [String: Any]) -> Bool {
        if object["isMeta"] as? Bool == true || object["isCompactSummary"] as? Bool == true { return true }
        if object["promptSource"] as? String == "system" { return true }
        if let origin = object["origin"] as? [String: Any], origin["kind"] as? String != "human" { return true }
        return false
    }

    /// Harness 行永不成為使用者泡泡，只可能產生背景任務通知、hand-back(§4.1),或 slash 指令載入的 skill:
    /// skill 全文以 harness 行記錄(沒有 `sourceToolUseID`),只顯示「已載入 skill」,不貼全文。
    /// 由 `Skill` 工具載入的(有 `sourceToolUseID`)已由呼叫本身顯示。
    private static func harnessParts(_ object: [String: Any]) -> [TranscriptPart] {
        let delegationParts = delegationReports(object)
        if !delegationParts.isEmpty { return delegationParts }
        guard object["isMeta"] as? Bool == true, object["sourceToolUseID"] == nil else { return [] }
        let prefix = "Base directory for this skill: "
        guard let text = texts(in: object).first, text.hasPrefix(prefix) else { return [] }
        let path = text.dropFirst(prefix.count).prefix { $0 != "\n" }
        guard let name = HostPathSyntax.lastComponent(String(path)), !name.isEmpty else { return [] }
        return [.skill(name: String(name))]
    }

    private static func userParts(_ object: [String: Any]) -> [TranscriptPart] {
        let content = (object["message"] as? [String: Any])?["content"]
        if let text = content as? String { return userTextParts(text) }
        var parts: [TranscriptPart] = []
        var images = 0
        for block in content as? [[String: Any]] ?? [] {
            switch block["type"] as? String {
            case "text":
                parts += userTextParts(block["text"] as? String ?? "")
            case "image":
                images += 1
            case "tool_result":
                parts.append(.toolResult(
                    callID: block["tool_use_id"] as? String,
                    text: toolResultText(block["content"]).truncated(to: 4000),
                    isError: block["is_error"] as? Bool ?? false
                ))
            default:
                break
            }
        }
        if images > 0 { parts.append(.images(images)) }
        parts += AgentFileReference.claudeToolResultFiles(object["toolUseResult"]).map(TranscriptPart.agentFile)
        return parts
    }

    private static func toolResultText(_ content: Any?) -> String {
        if let text = content as? String { return text }
        let blocks = content as? [[String: Any]] ?? []
        return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    static func texts(in object: [String: Any]) -> [String] {
        let content = (object["message"] as? [String: Any])?["content"]
        if let text = content as? String { return [text] }
        return (content as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
    }

    /// 使用者文字 → 片段:本地指令輸出成為系統註記，其餘清理後成為文字。
    static func userTextParts(_ raw: String) -> [TranscriptPart] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 中斷是 Claude 寫成 `user` 行的固定文字(有無 `interruptedMessageId` 都一樣);只認整段相符，使用者打的句子照常顯示。
        if trimmed == "[Request interrupted by user]" { return [.interruption(.stopped)] }
        if trimmed == "[Request interrupted by user for tool use]" { return [.interruption(.toolNotRun)] }
        for tag in ["local-command-stdout", "local-command-stderr"] {
            if let inner = wholeElement(tag, in: trimmed) {
                let note = ANSIText.strip(inner).replacingOccurrences(of: "`", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines).truncated(to: 600)
                return note.isEmpty ? [] : [.note(note)]
            }
        }
        if trimmed.hasPrefix("<bash-stdout>") || trimmed.hasPrefix("<bash-stderr>") {
            return [.shellOutput(shellOutput(trimmed))]
        }
        if let command = firstElement("bash-input", in: raw) {
            let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
            return command.isEmpty ? [] : [.shellInput(command)]
        }
        let text = cleanUserText(raw)
        return text.isEmpty ? [] : [.text(text)]
    }

    // MARK: - Shell `!` 指令

    /// 輸出各自的上限(F5.9)。
    static let shellOutputLimit = 20_000

    /// `<bash-stdout>…</bash-stdout><bash-stderr>…</bash-stderr>` → 輸出(F5.9)。
    static func shellOutput(_ text: String) -> ShellOutput {
        let stdout = shellStream(firstElement("bash-stdout", in: text) ?? "")
        let stderr = shellStream(firstElement("bash-stderr", in: text) ?? "")
        return ShellOutput(stdout: stdout.text, stderr: stderr.text, isTruncated: stdout.truncated || stderr.truncated)
    }

    /// 一個串流：「(Bash completed with no output)」視為空;HTML 跳脫只解一次(`&lt;`、`&gt;`,最後 `&amp;`),
    /// `<persisted-output>` 內不解並去掉標籤;去掉 ANSI 色碼與前後換行(行首空白是輸出的一部分，保留);截在 20,000 字。
    private static func shellStream(_ raw: String) -> (text: String, truncated: Bool) {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines) == "(Bash completed with no output)" { return ("", false) }
        var decoded = ""
        var rest = Substring(raw)
        while let open = rest.range(of: "<persisted-output>"),
              let close = rest.range(of: "</persisted-output>", range: open.upperBound..<rest.endIndex) {
            decoded += unescapeHTML(rest[..<open.lowerBound]) + rest[open.upperBound..<close.lowerBound]
            rest = rest[close.upperBound...]
        }
        decoded += unescapeHTML(rest)
        let text = ANSIText.strip(decoded).trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        guard text.count > shellOutputLimit else { return (text, false) }
        return (String(text.prefix(shellOutputLimit)), true)
    }

    private static func unescapeHTML(_ text: Substring) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static let pastedContent: NSRegularExpression = {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: #"<pasted_content id="([0-9A-Za-z]+)">([\s\S]*?)</pasted_content id="\1">"#)
    }()

    /// 行為規格 §4.1「使用者文字清理」。
    static func cleanUserText(_ raw: String) -> String {
        var text = raw
        // 長貼上:`<pasted_content id="N">…</pasted_content id="N">` 解開(#79)。
        if text.contains("<pasted_content") { text = text.replacingMatches(pastedContent, with: "$2") }
        if let command = firstElement("command-name", in: text) {
            let args = (firstElement("command-args", in: text) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return args.isEmpty ? command.trimmingCharacters(in: .whitespacesAndNewlines) : "\(command.trimmingCharacters(in: .whitespacesAndNewlines)) \(args)"
        }
        if let command = firstElement("bash-input", in: text) {
            // 排隊中的 prompt 才會走到這裡(對話紀錄的使用者行由 `userTextParts` 轉成 `.shellInput`)。
            return "! " + command.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 剝掉開頭的 harness 元素(標籤名含 `_`、`-`,或 heartbeat、image)。人打的 task-notification、agent-message 保留。
        while true {
            let head = text.drop { $0.isWhitespace }
            guard let match = head.firstMatch(of: /^<([A-Za-z][A-Za-z0-9_-]*)(\s[^>]*)?>/) else { break }
            let name = String(match.output.1)
            guard name.contains("_") || name.contains("-") || name == "heartbeat" || name == "image",
                  name != "task-notification", name != "agent-message",
                  let close = head.range(of: "</\(name)>") else { break }
            text = String(head[close.upperBound...])
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 排隊中的 prompt

    /// Claude 忙碌時送進來的 prompt 只以 `queued_command` attachment 記錄,不會有 `user` 行(#77)。
    private static func queuedPrompt(_ object: [String: Any], id: String, date: Date?, isSidechain: Bool) -> TranscriptMessage? {
        guard let attachment = object["attachment"] as? [String: Any],
              attachment["type"] as? String == "queued_command" else { return nil }
        // 排隊中的任務通知(只有 harness 寫的才算;人打的是 prompt 模式)。
        if attachment["commandMode"] as? String == "task-notification", let prompt = attachment["prompt"] as? String,
           (attachment["origin"] as? [String: Any])?["kind"] as? String != "human" {
            let parts = taskNotifications(in: prompt).map(TranscriptPart.taskNotification)
            guard !parts.isEmpty else { return nil }
            let when = (attachment["timestamp"] as? String).flatMap(TranscriptJSON.date) ?? date
            return TranscriptMessage(id: id, role: .system, date: when, isSidechain: isSidechain, parts: parts)
        }
        guard attachment["commandMode"] as? String == "prompt",
              let prompt = attachment["prompt"] as? String else { return nil }
        if let origin = attachment["origin"] as? [String: Any], origin["kind"] as? String != "human" { return nil }
        let text = cleanUserText(prompt)
        guard !text.isEmpty else { return nil }
        let when = (attachment["timestamp"] as? String).flatMap(TranscriptJSON.date) ?? date
        return TranscriptMessage(id: id, role: .user, date: when, isSidechain: isSidechain, parts: [.text(text)])
    }

    // MARK: - 工具

    /// 沒有 `uuid` 的行：以行內容算確定性雜湊(FNV-1a 64),每次讀都得到同一個 id。
    /// 主機讀取時已剝掉圖片資料，所以雜湊的就是去除圖片後的內容。
    static func stableID(of line: String) -> String {
        "line-" + StableHash.fnv1a(line)
    }

    private static func wholeElement(_ tag: String, in text: String) -> String? {
        guard text.hasPrefix("<\(tag)>"), text.hasSuffix("</\(tag)>") else { return nil }
        let inner = text.dropFirst(tag.count + 2).dropLast(tag.count + 3)
        return inner.contains("<\(tag)>") ? nil : String(inner)
    }

    private static func firstElement(_ tag: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(tag)>"), let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex) else {
            return nil
        }
        return String(text[open.upperBound..<close.lowerBound])
    }

}

