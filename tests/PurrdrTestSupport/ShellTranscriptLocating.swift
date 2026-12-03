import Foundation
import PurrdrCore

// 讀 `LocalShellHost` 家目錄裡的真檔案,只在 macOS(`swift test`)提供。
#if os(macOS)

/// 測試替身用的對話紀錄定位:在家目錄的暫存資料夾裡找檔案,規則與主機服務的位置規則相同(行為規格 §4.1–4.5)。
/// app 不定位對話紀錄(SSH 的定位腳本已刪除,#783;定位在主機服務),這裡只讓聊天與列表的測試有檔案可讀。
enum ShellTranscriptLocating {
    static func locate(_ location: TranscriptLocation, home: URL) throws -> TranscriptFile {
        guard location.isSafe else { throw TranscriptReadError.invalidReference }
        let path: String
        switch location.reference {
        case .path(let reported):
            path = reported
        case .id(let id):
            path = try find(id: id, location: location, home: home)
        }
        guard let data = FileManager.default.contents(atPath: path) else {
            // 檔案在但讀不了(權限)是錯誤,不是缺席(R-I10)。
            throw FileManager.default.fileExists(atPath: path) ? TranscriptReadError.unreadable : TranscriptReadError.absent
        }
        let header = location.locator.readsHeader ? headerLines(of: data) : []
        return try TranscriptReader.locatedFile(lines: [path, String(data.count)] + header, for: location)
    }

    /// 呼叫 `callID` 啟動的 subagent 檔:`<session 資料夾>/subagents/*.meta.json` 裡 `toolUseId` 相符的那個。
    static func locateSubagent(sessionFolder: String, callID: String) throws -> String {
        guard ClaudeTranscript.isSafeSessionID(callID) else { throw TranscriptReadError.invalidReference }
        let folder = URL(filePath: sessionFolder).appending(path: "subagents")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        for name in names.sorted() where name.hasSuffix(".meta.json") {
            guard let data = FileManager.default.contents(atPath: folder.appending(path: name).path(percentEncoded: false)),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["toolUseId"] as? String == callID else { continue }
            return folder.appending(path: String(name.dropLast(".meta.json".count)) + ".jsonl").path(percentEncoded: false)
        }
        throw TranscriptReadError.absent
    }

    private static func find(id: String, location: TranscriptLocation, home: URL) throws -> String {
        let fileManager = FileManager.default
        func children(_ directory: URL) -> [URL] {
            (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        }
        func files(under directory: URL, depth: Int) -> [URL] {
            guard depth >= 0 else { return [] }
            return children(directory).flatMap { entry -> [URL] in
                var isDirectory: ObjCBool = false
                fileManager.fileExists(atPath: entry.path(percentEncoded: false), isDirectory: &isDirectory)
                return isDirectory.boolValue ? files(under: entry, depth: depth - 1) : [entry]
            }
        }
        func exactlyOne(_ candidates: [String]) throws -> String {
            let unique = Set(candidates)
            if unique.isEmpty { throw TranscriptReadError.absent }
            if unique.count > 1 { throw TranscriptReadError.ambiguous }
            return unique.first!
        }
        switch location.locator {
        case .claude:
            let projects = home.appending(path: ".claude/projects")
            let expected = projects.appending(path: ClaudeTranscript.projectFolder(forCWD: location.cwd)).appending(path: "\(id).jsonl")
            if fileManager.fileExists(atPath: expected.path(percentEncoded: false)) { return expected.path(percentEncoded: false) }
            // worktree 後備:其他專案資料夾裡完全相同的檔名。
            let others = children(projects).map { $0.appending(path: "\(id).jsonl") }
                .filter { fileManager.fileExists(atPath: $0.path(percentEncoded: false)) }
            guard let first = others.first else { throw TranscriptReadError.absent }
            return first.path(percentEncoded: false)
        case .grok:
            let sessions = home.appending(path: ".grok/sessions")
            let folders = children(sessions).flatMap(children).filter { $0.lastPathComponent == id }
            return try exactlyOne(folders.map { $0.appending(path: "updates.jsonl").path(percentEncoded: false) })
        case .antigravity:
            return home.appending(path: ".gemini/antigravity-cli/brain/\(id)/.system_generated/logs/transcript.jsonl").path(percentEncoded: false)
        case .piJournal:
            var roots = [".pi/agent/sessions", ".omp/agent/sessions", ".omp/agent/profiles"].map { home.appending(path: $0) }
            roots.append(home.appending(path: ".local/share/omp"))
            let matches = roots.flatMap { files(under: $0, depth: 3) }
                .filter { $0.lastPathComponent == "\(id).jsonl" || $0.lastPathComponent.hasSuffix("_\(id).jsonl") }
            return try exactlyOne(matches.map { $0.path(percentEncoded: false) })
        case .codex:
            let root = home.appending(path: ".codex")
            let rollouts = ["sessions", "archived_sessions"].flatMap { files(under: root.appending(path: $0), depth: 6) }
                .filter { $0.lastPathComponent.hasPrefix("rollout-") }
            func matches(_ suffix: String) -> [String] {
                rollouts.filter { $0.lastPathComponent.hasSuffix("-\(id)\(suffix)") || $0.lastPathComponent.contains("-\(id)_") && $0.lastPathComponent.hasSuffix(suffix) }
                    .map { $0.path(percentEncoded: false) }
            }
            let plain = matches(".jsonl")
            if plain.isEmpty, !matches(".jsonl.zst").isEmpty { throw TranscriptReadError.compressed }
            return try exactlyOne(plain)
        default:
            throw TranscriptReadError.invalidReference
        }
    }

    /// 檔案前兩行(位置規則要檢查 header 時用)。
    private static func headerLines(of data: Data) -> [String] {
        data.split(separator: 0x0A, maxSplits: 2, omittingEmptySubsequences: false).prefix(2).map { String(decoding: $0, as: UTF8.self) }
    }
}

#endif
