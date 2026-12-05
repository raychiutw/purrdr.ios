import Foundation
import PurrdrCore

/// 測試替身扮演主機時,從 Claude 工具結果的 `toolUseResult` 算檔案卡片(真主機由主機服務算)。
extension AgentFileReference {
    /// Claude 工具結果行頂層的 `toolUseResult` → 檔案參照(寫檔、讀圖片、工具結果帶圖)。
    ///
    /// Read 圖片的 `toolUseResult` 沒有路徑：`path` 留空，由 `Conversation` 以同一行的工具結果對回呼叫的路徑。
    /// MCP 工具帶圖時 `toolUseResult` 是區塊陣列，另存的檔案記在 `[Image: source: <路徑>]` 文字裡(#223)。
    static func claudeToolResultFiles(_ value: Any?) -> [AgentFileReference] {
        if let blocks = value as? [[String: Any]] {
            return blocks.compactMap { block in
                guard block["type"] as? String == "text", let text = block["text"] as? String,
                      let path = imageSource(in: text) else { return nil }
                return AgentFileReference(origin: .toolImage, path: path)
            }
        }
        guard let result = value as? [String: Any] else { return [] }
        if result["type"] as? String == "image" {
            let file = result["file"] as? [String: Any]
            let dimensions = file?["dimensions"] as? [String: Any]
            let pixelSize = (dimensions?["originalWidth"] as? Int).flatMap { width in
                (dimensions?["originalHeight"] as? Int).map { ImagePixelSize(width: width, height: $0) }
            }.flatMap { $0.isKnown ? $0 : nil }
            return [AgentFileReference(
                origin: .readImage, path: "", byteCount: file?["originalSize"] as? Int, mediaType: file?["type"] as? String, pixelSize: pixelSize
            )]
        }
        return claudeToolResult(result).map { [$0] } ?? []
    }

    /// `[Image: source: <絕對路徑>]` 的路徑。
    private static func imageSource(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "[Image: source: "
        guard trimmed.hasPrefix(prefix), trimmed.hasSuffix("]") else { return nil }
        let path = String(trimmed.dropFirst(prefix.count).dropLast())
        return HostPathSyntax.isAbsolute(path) ? path : nil
    }

    /// Claude 工具結果行頂層的 `toolUseResult` → 檔案參照(欄位依 #223 錄製樣本，沒有官方 schema)。
    /// `Write` 帶 `type: create／update` 與 `content`;`Edit` 沒有 `type`,帶 `structuredPatch`。其他結果回 `nil`。
    static func claudeToolResult(_ result: [String: Any]) -> AgentFileReference? {
        guard let path = result["filePath"] as? String, !path.isEmpty else { return nil }
        switch result["type"] as? String {
        case "create", "update":
            guard let content = result["content"] as? String else { return nil }
            return AgentFileReference(
                origin: result["type"] as? String == "create" ? .created : .overwritten, path: path,
                snapshot: .content(String(content.prefix(snapshotLimit)), isTruncated: content.count > snapshotLimit),
                byteCount: content.utf8.count
            )
        case nil:
            guard let patch = result["structuredPatch"] as? [[String: Any]] else { return nil }
            return AgentFileReference(origin: .edited, path: path, snapshot: .edit(AgentFileEdit(claudePatch: patch)))
        default:
            return nil
        }
    }
}

extension AgentFileEdit {
    init(claudePatch: [[String: Any]]) {
        let hunks = claudePatch.map { hunk in
            AgentFileHunk(
                oldStart: hunk["oldStart"] as? Int ?? 0, oldLines: hunk["oldLines"] as? Int ?? 0,
                newStart: hunk["newStart"] as? Int ?? 0, newLines: hunk["newLines"] as? Int ?? 0,
                lines: hunk["lines"] as? [String] ?? []
            )
        }
        let lines = hunks.flatMap(\.lines)
        // hunk 依序保留到總字數達上限;增刪行數照完整的 patch 算。
        var kept: [AgentFileHunk] = []
        var budget = AgentFileReference.snapshotLimit
        for var hunk in hunks {
            let fitting = hunk.lines.prefix { line in
                budget -= line.count + 1
                return budget >= 0
            }
            guard fitting.count == hunk.lines.count else {
                hunk.lines = Array(fitting)
                if !hunk.lines.isEmpty { kept.append(hunk) }
                break
            }
            kept.append(hunk)
        }
        self.init(hunks: kept, addedLines: lines.count { $0.hasPrefix("+") }, removedLines: lines.count { $0.hasPrefix("-") },
                  isTruncated: kept != hunks)
    }
}
