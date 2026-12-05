import Foundation
import Synchronization

/// 原始碼掃描守門測試共用的讀取與比對(#913)。
/// 舊做法:每個守門測試各自遍歷 `src/`、逐檔逐 pattern 呼叫 `range(of:options: .regularExpression)`,
/// 每次呼叫都重新編譯一次正則(47 個 pattern × 數百檔 ≈ 數萬次編譯),單跑約 25 秒,
/// CI 上與其他測試平行搶 CPU 時超過 60 秒時限。
/// 這裡:同一進程內每個資料夾只讀一次,pattern 只編譯一次。
enum SourceTree {
    struct Source: Sendable {
        let url: URL
        let text: String
    }

    struct Unreadable: Error {}

    private struct State {
        var cache: [String: [Source]] = [:]
        var reads = 0
    }

    private static let state = Mutex(State())

    /// 實際讀檔的檔案數(測試用,確認快取有效)。
    static var filesRead: Int { state.withLock { $0.reads } }

    /// `directory` 底下所有 `.swift` 檔與內容;同一進程內只讀一次。
    static func swiftSources(under directory: URL) throws -> [Source] {
        let key = directory.standardizedFileURL.path
        if let cached = state.withLock({ $0.cache[key] }) { return cached }
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            throw Unreadable()
        }
        var sources: [Source] = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            sources.append(Source(url: file, text: try String(contentsOf: file, encoding: .utf8)))
        }
        state.withLock {
            $0.cache[key] = sources
            $0.reads += sources.count
        }
        return sources
    }
}

/// 預先編譯好的正則清單:一個 pattern 編譯一次,比對語意與 `range(of:options: .regularExpression)` 相同
/// (找得到任何一處就算)。
struct CompiledPatterns: Sendable {
    private let compiled: [(pattern: String, regex: NSRegularExpression)]

    init(_ patterns: [String]) {
        compiled = patterns.map { ($0, try! NSRegularExpression(pattern: $0)) }
    }

    /// 在 `text` 裡找得到的 pattern(依清單順序)。
    func matches(in text: String) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        return compiled.compactMap { $0.regex.firstMatch(in: text, range: range) != nil ? $0.pattern : nil }
    }
}
