import Foundation
import PurrdrCore

/// 測試替身扮演主機時的 Claude Code 對話紀錄分支判斷(主機服務 `claude_branch::current_branch_mask`,purrdr.host#201)。
///
/// rewind、編輯過的 prompt、重新生成都不刪紀錄:舊的行留在檔案裡,新行的 `parentUuid` 接回較早的行。
/// 使用者看到的只有「目前的鏈」:從最後一則 user／assistant 紀錄沿 `parentUuid`(為 null 時看 `logicalParentUuid`)往回走到的那一條。
/// - 工具結果與 `isMeta` 的 user 紀錄是附屬行:不當鏈尾、不算分叉,接在目前的鏈上就保留。
/// - 回溯到這批行裡找不到的 parent(分叉點不明)的片段,只有與目前的鏈缺同一個 parent 才算同一串,其他保留。
/// - sidechain、沒有 `uuid` 或沒有 `parentUuid` 欄位的行不參與,照舊保留。
///
/// 只在 `tests/PurrdrTestSupport`(app 不解析對話紀錄,ADR-0024);一致性由共用案例 `claude-transcript-cases.json` 守住。
enum HostSideClaudeBranch {
    private enum Kind { case prompt, side, other }

    private struct Line {
        var uuid: String
        var parent: String?
        var kind: Kind
    }

    private enum Top: Equatable {
        case root(String)
        case missing(String)
    }

    private static func parse(_ line: String) -> Line? {
        guard line.contains("\"uuid\""), let object = TranscriptJSON.object(line) else { return nil }
        if object["isSidechain"] as? Bool == true { return nil }
        func text(_ key: String) -> String? { (object[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        guard let uuid = text("uuid"), object.keys.contains("parentUuid") else { return nil }
        let kind: Kind = switch object["type"] as? String {
        case "assistant": .prompt
        case "user": object["isMeta"] as? Bool == true || isToolResultOnly(object) ? .side : .prompt
        default: .other
        }
        return Line(uuid: uuid, parent: text("parentUuid") ?? text("logicalParentUuid"), kind: kind)
    }

    private static func isToolResultOnly(_ object: [String: Any]) -> Bool {
        guard let blocks = (object["message"] as? [String: Any])?["content"] as? [[String: Any]], !blocks.isEmpty else { return false }
        return blocks.allSatisfy { $0["type"] as? String == "tool_result" }
    }

    /// 每行是否屬於目前的鏈(含附屬行);長度與 `lines` 相同。
    static func currentBranchMask(_ lines: [String]) -> [Bool] {
        let parsed = lines.map(parse)
        var parentOf: [String: String?] = [:]
        for line in parsed.compactMap({ $0 }) { parentOf[line.uuid] = line.parent }
        guard let leaf = parsed.compactMap({ $0 }).last(where: { $0.kind == .prompt }) else {
            return Array(repeating: true, count: lines.count)
        }

        var chain: Set<String> = []
        var current: String? = leaf.uuid
        while let uuid = current, chain.insert(uuid).inserted {
            current = parentOf[uuid] ?? nil
        }

        var tops: [String: Top] = [:]
        let leafTop = top(of: leaf.uuid, parentOf: parentOf, cache: &tops)
        var keptSides: Set<String> = []
        return parsed.map { line in
            guard let line else { return true }
            if chain.contains(line.uuid) { return true }
            let lineTop = top(of: line.uuid, parentOf: parentOf, cache: &tops)
            if case .missing = lineTop, lineTop != leafTop { return true }
            let attached = line.kind == .side && line.parent.map { chain.contains($0) || keptSides.contains($0) } == true
            if attached { keptSides.insert(line.uuid) }
            return attached
        }
    }

    /// 沿 parent 回溯到的最上面:明確的根,或這批行裡找不到的 parent。
    private static func top(of start: String, parentOf: [String: String?], cache: inout [String: Top]) -> Top {
        var path: [String] = []
        var current = start
        let result: Top
        while true {
            if let cached = cache[current] { result = cached; break }
            if path.contains(current) { result = .root(current); break }
            path.append(current)
            guard let parent = parentOf[current] ?? nil else { result = .root(current); break }
            if parentOf[parent] != nil {
                current = parent
            } else {
                result = .missing(parent)
                break
            }
        }
        for node in path { cache[node] = result }
        return result
    }
}
