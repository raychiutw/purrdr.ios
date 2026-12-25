import Foundation
import PurrdrCore

/// 主機端算的「給人看的欄位」:使用者訊息的上傳清單、工具顯示名稱、模型顯示名稱(purrdr.host#349、spec #1401)。
/// app 不做這件事(只讀欄位);這是測試替身扮演主機用,**不進出貨 target**,
/// 與主機服務的一致性由共用案例(`upload-list-cases.json`、`tool-display-name-cases.json`、`model-display-cases.json`)守住。
public enum HostSideDisplayFields {
    /// 替整批訊息補上主機會帶的顯示欄位。
    public static func apply(to messages: [TranscriptMessage]) -> [TranscriptMessage] {
        messages.map { message in
            var message = message
            message.parts = message.parts.map { part in
                switch part {
                case .toolCall(let id, let name, let input, let path, _):
                    return .toolCall(id: id, name: name, input: input, path: path, displayName: name.isEmpty ? nil : displayName(ofTool: name))
                case .delegation(var call):
                    call.modelDisplay = call.model.map(displayName(ofModel:))
                    return .delegation(call)
                default:
                    return part
                }
            }
            if message.role == .user {
                let texts = message.parts.compactMap { if case .text(let text) = $0 { text } else { nil } }
                let images = message.parts.reduce(0) { total, part in if case .images(let count) = part { total + count } else { total } }
                message.uploads = uploads(texts: texts, images: images)
            }
            return message
        }
    }

    // MARK: - 工具與模型名稱

    /// MCP 工具 `mcp__X__Y` 顯示為「X Y」;其他原樣。
    public static func displayName(ofTool name: String) -> String {
        guard name.hasPrefix("mcp__") else { return name }
        return name.dropFirst(5).split(separator: "__").joined(separator: " ")
    }

    /// 去掉 `provider/` 前綴與 `[…]` 尾碼;`claude-opus-4-1-…` → 「Opus 4.1」;認不得的原樣。
    public static func displayName(ofModel model: String) -> String {
        let unprefixed = model.lastIndex(of: "/").map { String(model[model.index(after: $0)...]) } ?? model
        var id = unprefixed
        if let bracket = id.firstIndex(of: "[") { id = String(id[..<bracket]) }
        let tokens = id.split(separator: "-").map(String.init)
        guard id.hasPrefix("claude-"), tokens.count >= 2 else { return unprefixed }
        let isVersion = { (token: String) in token.count <= 2 && token.allSatisfy(\.isNumber) }
        let family: String
        let version: [String]
        if isVersion(tokens[1]) {  // index:exempt 前面已檢查 tokens 筆數
            version = Array(tokens.dropFirst().prefix(while: isVersion))
            guard let name = tokens.dropFirst(1 + version.count).first else { return model }
            family = name
        } else {
            family = tokens[1]  // index:exempt 前面已檢查 tokens 筆數
            version = Array(tokens.dropFirst(2).prefix(while: isVersion))
        }
        guard family.allSatisfy(\.isLetter) else { return model }
        let title = family.prefix(1).uppercased() + family.dropFirst()
        return version.isEmpty ? title : "\(title) \(version.joined(separator: "."))"
    }

    // MARK: - 上傳清單

    private static let imageMarker = try! NSRegularExpression(pattern: #"\[Image #\d+\]"#)

    /// 使用者訊息的上傳清單;沒有上傳相關內容是 `nil`。
    public static func uploads(texts: [String], images: Int) -> UploadList? {
        var kept: [String] = []
        var items: [UploadList.Item] = []
        var sawMarker = false
        func add(_ item: UploadList.Item) { if !items.contains(item) { items.append(item) } }
        for line in texts.joined(separator: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[Image: source: ") {
                guard trimmed.hasSuffix("]") else { return UploadList(state: .unknown) }
                let path = String(trimmed.dropFirst("[Image: source: ".count).dropLast())
                guard !path.isEmpty else { return UploadList(state: .unknown) }
                add(.init(kind: .image, path: path))
                continue
            }
            if isUploadPath(trimmed) {
                add(.init(kind: UploadedImages.hasImageExtension(trimmed) ? .image : .file, path: trimmed))
                continue
            }
            let original = String(line)
            let range = NSRange(original.startIndex..., in: original)
            let stripped = imageMarker.stringByReplacingMatches(in: original, range: range, withTemplate: "")
            if stripped != original {
                sawMarker = true
                if stripped.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            }
            kept.append(stripped)
        }
        let imageItems = items.filter { $0.kind == .image }.count
        guard !items.isEmpty || images > 0 || sawMarker else { return nil }
        return UploadList(
            state: .found, text: kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            imageCount: max(images, imageItems), items: items)
    }

    /// 一整行是上傳資料夾(暫存目錄底下的 `purrdr-uploads[-<uid>]` 或舊的 `.purrdr/uploads`)底下的絕對路徑。
    private static func isUploadPath(_ line: String) -> Bool {
        guard HostPathSyntax.isAbsolute(line), HostPathSyntax.isWindowsDrivePath(line) || !line.contains(" ") else { return false }
        let components = HostPathSyntax.components(line)
        guard components.count >= 3, let name = components.last, !name.isEmpty else { return false }
        let parent = components[components.count - 2]
        if UploadedImages.isUploadFolderName(parent) { return true }
        return components.count >= 4 && parent == "uploads" && components[components.count - 3] == ".purrdr"
    }

    // MARK: - session 標題

    /// 主機判斷終端機標題是不是 Agent 的預設標題(`title_is_default`),不是才有使用者取的名字(`session_title`)。
    /// 規則:herdr 的 session 標題優先、沒有才用終端機標題(Codex 只取「 | 」之前);預設標題、resume 指令、像 session id 的字串、空白都算預設。
    public static func sessionTitle(agent: String?, herdrTitle: String?, terminalTitle: String?) -> (isDefault: Bool, title: String?) {
        let candidate: String? = if agent == "codex" {
            terminalTitle.flatMap { title in title.range(of: " | ", options: .backwards).map { String(title[..<$0.lowerBound]) } }
        } else {
            herdrTitle ?? terminalTitle
        }
        guard let title = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty, !isDefaultTitle(title) else { return (true, nil) }
        return (false, title)
    }

    private static func isDefaultTitle(_ title: String) -> Bool {
        let lowered = title.lowercased()
        if ["claude code", "claude", "codex", "agy"].contains(lowered) { return true }
        if lowered.contains("--resume") || lowered.contains("--continue") || lowered.hasPrefix("codex resume") { return true }
        return containsUUIDPrefix(lowered)
    }

    /// 等同 `/[0-9a-f]{8}-[0-9a-f]{4}/`(以 Character 比對)。
    private static func containsUUIDPrefix(_ text: String) -> Bool {
        func isHex(_ c: Character) -> Bool {
            guard let v = c.asciiValue else { return false }
            return (48...57).contains(v) || (97...102).contains(v)
        }
        var hexRun = 0
        var afterDash = -1
        for c in text {
            if afterDash >= 0 {
                if isHex(c) {
                    afterDash += 1
                    if afterDash == 4 { return true }
                    continue
                }
                afterDash = -1
            }
            if isHex(c) {
                hexRun += 1
            } else {
                if c == "-", hexRun >= 8 { afterDash = 0 }
                hexRun = 0
            }
        }
        return false
    }
}
