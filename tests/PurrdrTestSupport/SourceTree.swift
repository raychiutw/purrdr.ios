import Foundation
import Synchronization

/// 原始碼掃描守門測試共用的讀取與比對(#913、#1625)。
///
/// 守門測試是同步、吃 CPU 的工作,執行時佔住一條 cooperative 執行緒;CI runner 核心少,幾條重的就把整個 pool 佔滿,
/// 同時段不相干測試的 `await` 一起逾時(#1476、#1625)。所以共用工作只做一次、比對要便宜:
/// - 同一進程內每個資料夾只讀一次。
/// - 找固定字串用位元組搜尋(`containsBytes`),不用 `String.contains`(標準函式庫的泛型搜尋,Debug 建置下整個 src 要好幾秒)。
/// - 正規式只編譯一次,且先以必定出現的固定字串快篩,整個檔案沒有那段字就不跑正規式。
/// - 切行用 `byteLines`,整檔多條正規式用 `CompiledPatterns`。
///
/// 其他重測試同理:逐像素的迴圈走緩衝區指標;不自寫「跑 N 次、每次 sleep」的期限迴圈(滿載時期限先到),一律 `pollUntil`／`pollWhile`。
/// 卡住時對 `swiftpm-testing-helper` 跑 `sample <pid> 3`,看 cooperative 執行緒停在哪個測試。
public enum SourceTree {
    public struct Source: Sendable {
        public let url: URL
        public let text: String

        public func contains(_ literal: String) -> Bool { text.containsBytes(literal) }
    }

    public struct Unreadable: Error {}

    private static let shared = Reader()

    /// `directory` 底下所有 `.swift` 檔與內容;同一進程內只讀一次。
    public static func swiftSources(under directory: URL) throws -> [Source] {
        try shared.swiftSources(under: directory)
    }

    /// 一份獨立的快取。守門共用 `swiftSources(under:)`;測試要數讀檔次數時自己建一個並注入讀檔器,
    /// 不受同時在跑的其他 suite 影響。
    public final class Reader: Sendable {
        private let cache = OncePerKey<[Source]>()
        private let read: @Sendable (URL) throws -> String

        public init(read: @escaping @Sendable (URL) throws -> String = { try String(contentsOf: $0, encoding: .utf8) }) {
            self.read = read
        }

        public func swiftSources(under directory: URL) throws -> [Source] {
            try cache.value(for: directory.standardizedFileURL.path) {
                guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else {
                    throw Unreadable()
                }
                var sources: [Source] = []
                for case let file as URL in enumerator where file.pathExtension == "swift" {
                    var text = try read(file)
                    text.makeContiguousUTF8()
                    sources.append(Source(url: file, text: text))
                }
                return sources
            }
        }
    }
}

/// 每個鍵只載入一次。全域鎖只用來取該鍵的登記,載入(讀檔、切 token)在該鍵自己的鎖裡做:
/// 不同鍵互不等待,同一鍵的後到者等第一個做完。
public final class OncePerKey<Value: Sendable>: Sendable {
    private final class Entry: @unchecked Sendable {
        let lock = NSLock()
        var value: Value?
    }

    private let entries = Mutex<[String: Entry]>([:])

    public init() {}

    /// `keep` 回 `false` 的結果不留,下次重新載入;`load` 丟錯也不留。
    public func value(for key: String, keep: (Value) -> Bool = { _ in true }, load: () throws -> Value) rethrows -> Value {
        let entry = entries.withLock { entries in
            if let entry = entries[key] { return entry }
            let entry = Entry()
            entries[key] = entry
            return entry
        }
        entry.lock.lock()
        defer { entry.lock.unlock() }
        if let value = entry.value { return value }
        let value = try load()
        if keep(value) { entry.value = value }
        return value
    }
}

extension StringProtocol {
    /// 以 UTF-8 位元組找固定字串(`memmem`),和 `String.contains` 有兩個差別:
    /// - 不看字位叢集邊界,會多命中(守門更嚴)。
    /// - 不做 Unicode 正規等價:同一個字的 NFC 與 NFD 寫法(例如 é)位元組不同,`String.contains` 命中而這裡不會。
    ///   守門的固定字串是 ASCII 與中文詞,沒有這種拼法差異;要比對會分解的字元時不要用它。
    public func containsBytes(_ literal: String) -> Bool {
        var needle = literal
        needle.makeContiguousUTF8()
        func search(_ haystack: UnsafeBufferPointer<UInt8>) -> Bool {
            needle.utf8.withContiguousStorageIfAvailable { needle in
                guard let pattern = needle.baseAddress, !needle.isEmpty else { return false }
                guard let base = haystack.baseAddress else { return false }
                return memmem(base, haystack.count, pattern, needle.count) != nil
            } ?? false
        }
        return utf8.withContiguousStorageIfAvailable(search) ?? ContiguousArray(utf8).withUnsafeBufferPointer(search)
    }
}

extension String {
    /// 依換行位元組切行(含空行)。`split(separator: "\n")` 逐字位叢集比對,Debug 建置下整個 src 要好幾秒。
    public var byteLines: [String] {
        var copy = self
        return copy.withUTF8 { bytes in
            bytes.split(separator: 0x0A, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        }
    }
}

/// 預先編譯好的正則清單:一個 pattern 編譯一次,比對語意與 `range(of:options: .regularExpression)` 相同
/// (找得到任何一處就算)。
public struct CompiledPatterns: Sendable {
    private let compiled: [(pattern: String, literal: String?, regex: NSRegularExpression)]

    public init(_ patterns: [String]) {
        compiled = patterns.map { ($0, Self.requiredLiteral(of: $0), try! NSRegularExpression(pattern: $0)) }
    }

    /// 在 `text` 裡找得到的 pattern(依清單順序)。
    public func matches(in text: String) -> [String] {
        var range: NSRange?
        return compiled.compactMap { entry in
            if let literal = entry.literal, !text.containsBytes(literal) { return nil }
            let searched = range ?? NSRange(text.startIndex..., in: text)
            range = searched
            return entry.regex.firstMatch(in: text, range: searched) != nil ? entry.pattern : nil
        }
    }

    /// 任何命中都一定含有的固定字串:pattern 開頭(可帶 `\b`)的連續英數與底線。判斷不出來回 `nil`(照跑正規式)。
    /// 最外層有 `|`、或帶行內旗標(`(?i)` 之類)時不快篩;緊接量詞的最後一個字可能不出現,拿掉。
    public static func requiredLiteral(of pattern: String) -> String? {
        if pattern.contains("(?") { return nil }
        var depth = 0
        var inClass = false
        var escaped = false
        for character in pattern {
            if escaped { escaped = false; continue }
            switch character {
            case "\\": escaped = true
            case "[": inClass = true
            case "]": inClass = false
            case "(" where !inClass: depth += 1
            case ")" where !inClass: depth -= 1
            case "|" where !inClass && depth == 0: return nil
            default: break
            }
        }
        var rest = Substring(pattern)
        if rest.hasPrefix(#"\b"#) { rest = rest.dropFirst(2) }
        var literal = rest.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
        if let next = rest.dropFirst(literal.count).first, "?*{".contains(next) { literal = literal.dropLast() }
        return literal.count >= 3 ? String(literal) : nil
    }
}
