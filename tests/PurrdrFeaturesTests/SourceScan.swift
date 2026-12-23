import Foundation
import PurrdrTestSupport
import Synchronization

/// 原始碼守門的共用 helper(#673):遞迴列出指定 target 的 Swift 檔,去掉註解,字串字面值收成單一 token,
/// 以 token 比對(空白、換行與縮排不影響結果),命中時回報檔案與行號。
///
/// - 註解不進 token(命中不會來自註解);要看註解本身(例如 `// listAction:exempt` 這類豁免標記)用 `SourceFile.comments`。
/// - 字串字面值是一個 `.string` token,內文不會被拆開比對:`Capsule()` 不會命中 `"Capsule()"` 這種字串;
///   要找字串內容,pattern 裡明確寫出字串字面值(例如 `#".alert("Sign Out?""#`)。
/// - pattern 用同一個掃描器切 token,所以 `.frame(width:` 與 `. frame ( width :` 等價。
///   identifier 與字串 token 可用 `*` 萬用字元(`*errorText*` 命中 `errorTextColor`),其他 token 一律完全相等。
struct SourceToken: Equatable {
    enum Kind: Equatable { case identifier, number, string, punctuation }
    var kind: Kind
    /// identifier／number／punctuation 是原文;string 是引號之間的原始內文(不處理跳脫與插值)。
    var text: String
    /// 1 起算的行號(字串是起頭那一行)。
    var line: Int
}

struct SourceComment: Equatable {
    var line: Int
    var text: String
}

/// 一次命中:所在檔案、行號與 token 位置。
struct SourceMatch: Equatable {
    var file: String
    var line: Int
    /// 在該檔(或切片)token 陣列裡的起訖位置(半開區間)。
    var range: Range<Int>

    var location: String { "\(file):\(line)" }
}

/// 一個檔案的 token 位置索引(token 原文 → 出現位置,由小到大),第一次比對時建立。
/// 守門逐 pattern 掃整個 src,每個位置都比一次在 Debug 建置下要好幾秒、佔住 cooperative 執行緒(#1625);
/// 有索引只需要看 pattern 裡最少見那個 token 出現的地方。
final class SourceTokenIndex: Sendable {
    /// 原始檔全文:pattern 的固定字串不在裡面就一定不會命中,連索引都不用建。
    let text: String
    private let positions = Mutex<[String: [Int]]?>(nil)

    init(text: String) {
        var text = text
        text.makeContiguousUTF8()
        self.text = text
    }

    func positions(in tokens: [SourceToken]) -> [String: [Int]] {
        positions.withLock { cached in
            if let cached { return cached }
            var built: [String: [Int]] = [:]
            for index in tokens.indices { built[tokens[index].text, default: []].append(index) }
            cached = built
            return built
        }
    }
}

/// 切好的 pattern:每個字串只切一次。
private struct SourcePattern: Sendable {
    var wanted: [SourceToken]
    /// 萬用字元的判斷(`String.contains`)每個 pattern 只做一次,不放在逐 token 比對裡。
    var wildcard: [Bool]
    /// 任何命中都一定出現在原文裡的最長固定字串(某個 token,或萬用字元之間的一段);沒有可用的是 `nil`。
    var literal: String?

    private static let cache = Mutex<[String: SourcePattern]>([:])

    static func compiled(_ pattern: String) -> SourcePattern {
        if let cached = cache.withLock({ $0[pattern] }) { return cached }
        let wanted = SourceScanner.scan(pattern, wildcards: true).tokens
        let fragments = wanted.flatMap { $0.text.split(separator: "*").map(String.init) }
        let compiled = SourcePattern(
            wanted: wanted, wildcard: wanted.map { ($0.kind == .identifier || $0.kind == .string) && $0.text.contains("*") },
            literal: fragments.max { $0.utf8.count < $1.utf8.count })
        cache.withLock { $0[pattern] = compiled }
        return compiled
    }
}

/// token 的一段連續範圍(整個檔案、一個宣告、一個大括號區塊或一個修飾鏈)。
struct SourceSlice {
    var file: String
    var tokens: [SourceToken] { didSet { index = nil } }
    /// 只有整個檔案的切片帶索引;其餘切片很小,逐位置比對。
    var index: SourceTokenIndex?

    init(file: String, tokens: [SourceToken], index: SourceTokenIndex? = nil) {
        self.file = file
        self.tokens = tokens
        self.index = index
    }

    func matches(_ pattern: String) -> [SourceMatch] {
        let compiled = SourcePattern.compiled(pattern)
        let wanted = compiled.wanted, wildcard = compiled.wildcard
        guard !wanted.isEmpty, tokens.count >= wanted.count else { return [] }
        let last = tokens.count - wanted.count
        var starts: [Int]?
        if let index {
            if let literal = compiled.literal, !index.text.containsBytes(literal) { return [] }
            let positions = index.positions(in: tokens)
            var fewest = Int.max
            for offset in wanted.indices where !wildcard[offset] {
                let found = positions[wanted[offset].text] ?? []
                if found.count >= fewest { continue }
                fewest = found.count
                starts = found.compactMap { $0 >= offset && $0 - offset <= last ? $0 - offset : nil }
                if found.isEmpty { return [] }
            }
        }
        var result: [SourceMatch] = []
        for start in starts ?? Array(0 ... last) {
            var hit = true
            for offset in wanted.indices {
                let expected = wanted[offset], actual = tokens[start + offset]
                let same = expected.kind == actual.kind
                    && (wildcard[offset] ? SourceScanner.glob(Array(expected.text), Array(actual.text)) : expected.text == actual.text)
                if !same { hit = false; break }
            }
            if hit { result.append(SourceMatch(file: file, line: tokens[start].line, range: start ..< start + wanted.count)) }
        }
        return result
    }

    func contains(_ pattern: String) -> Bool { !matches(pattern).isEmpty }
    func count(_ pattern: String) -> Int { matches(pattern).count }

    /// 自訂條件的命中(例如「前面不是識別字的 `.green`」):`index` 是 token 位置。
    func matches(where predicate: (_ tokens: [SourceToken], _ index: Int) -> Bool) -> [SourceMatch] {
        tokens.indices.filter { predicate(tokens, $0) }
            .map { SourceMatch(file: file, line: tokens[$0].line, range: $0 ..< $0 + 1) }
    }

    /// `keyword name` 起到對應右大括號的宣告(例:`declaration("struct", "TopBarToolbar")`、`("func", "appSheetList")`)。
    func declaration(_ keyword: String, _ name: String) -> SourceSlice? {
        for index in tokens.indices.dropLast()
        where tokens[index].kind == .identifier && tokens[index].text == keyword
            && tokens[index + 1].kind == .identifier && tokens[index + 1].text == name {
            guard let open = tokens[(index + 2)...].firstIndex(where: { $0.text == "{" && $0.kind == .punctuation }),
                  let close = SourceScanner.closer(of: open, in: tokens) else { continue }
            return SourceSlice(file: file, tokens: Array(tokens[index ... close]))
        }
        return nil
    }

    /// pattern 命中處之後的大括號區塊(中間可有一組小括號,例如 `.swipeActions(edge: .trailing) { … }`);回傳的切片含大括號。
    func blocks(after pattern: String) -> [SourceSlice] {
        matches(pattern).compactMap { match in
            var cursor = match.range.upperBound
            if cursor < tokens.count, tokens[cursor].text == "(", let close = SourceScanner.closer(of: cursor, in: tokens) {
                cursor = close + 1
            }
            guard cursor < tokens.count, tokens[cursor].text == "{",
                  let close = SourceScanner.closer(of: cursor, in: tokens) else { return nil }
            return SourceSlice(file: file, tokens: Array(tokens[cursor ... close]))
        }
    }

    /// 第一個 pattern 命中處起算的 `count` 個 token(用在「某個字串附近」這種沒有結構可抓的地方)。
    func window(after pattern: String, tokens count: Int) -> SourceSlice? {
        guard let match = matches(pattern).first else { return nil }
        let start = match.range.lowerBound
        return SourceSlice(file: file, tokens: Array(tokens[start ..< min(tokens.count, start + count)]))
    }

    /// 命中處呼叫(第一組小括號,連同尾隨閉包)之後接著的修飾鏈 `.a(...).b { … }`,不含呼叫本身。
    func modifierChain(after match: SourceMatch) -> SourceSlice {
        var cursor = match.range.lowerBound
        while cursor < tokens.count, tokens[cursor].text != "(" { cursor += 1 }
        guard cursor < tokens.count, let close = SourceScanner.closer(of: cursor, in: tokens) else {
            return SourceSlice(file: file, tokens: [])
        }
        let chainStart = SourceScanner.skipClosures(from: close + 1, in: tokens)
        var end = chainStart
        while end + 1 < tokens.count, tokens[end].text == ".", tokens[end + 1].kind == .identifier {
            end += 2
            if end < tokens.count, tokens[end].text == "(", let paren = SourceScanner.closer(of: end, in: tokens) { end = paren + 1 }
            end = SourceScanner.skipClosures(from: end, in: tokens)
        }
        return SourceSlice(file: file, tokens: Array(tokens[chainStart ..< end]))
    }

    /// 命中處(必須是 `.name`)所在修飾鏈的起頭識別字,例:`Button("x") { }.tint(.red).confirmationDialog(` → `Button`。
    func chainRoot(of match: SourceMatch) -> String? {
        var cursor = match.range.lowerBound
        while cursor > 0 {
            let previous = tokens[cursor - 1]
            switch previous.text {
            case ")", "]", "}":
                guard previous.kind == .punctuation, let open = SourceScanner.opener(of: cursor - 1, in: tokens) else { return nil }
                cursor = open
            case ".":
                cursor -= 1
            case ":":  // 帶標籤的尾隨閉包 `Button { … } label: { … }`
                guard cursor >= 3, tokens[cursor - 2].kind == .identifier, tokens[cursor - 3].text == "}" else { return nil }
                cursor -= 2
            default:
                guard previous.kind == .identifier else { return nil }
                if cursor >= 2, tokens[cursor - 2].text == "." { cursor -= 2; continue }
                return previous.text
            }
        }
        return nil
    }
}

/// 一個 Swift 原始檔。
struct SourceFile {
    var name: String
    var comments: [SourceComment]
    var all: SourceSlice

    init(name: String, text: String) {
        let scanned = SourceScanner.scan(text)
        self.name = name
        comments = scanned.comments
        all = SourceSlice(file: name, tokens: scanned.tokens, index: SourceTokenIndex(text: text))
    }

    var tokens: [SourceToken] { all.tokens }
    func matches(_ pattern: String) -> [SourceMatch] { all.matches(pattern) }
    func contains(_ pattern: String) -> Bool { all.contains(pattern) }
    func count(_ pattern: String) -> Int { all.count(pattern) }
    func declaration(_ keyword: String, _ name: String) -> SourceSlice? { all.declaration(keyword, name) }

    /// 行號範圍內(含)有沒有包含這段文字的註解。
    func hasComment(containing text: String, in lines: ClosedRange<Int>) -> Bool {
        comments.contains { lines.contains($0.line) && $0.text.contains(text) }
    }
}

enum SourceScanError: Error, CustomStringConvertible {
    case notFound(String)
    var description: String {
        switch self {
        case .notFound(let name): "找不到原始檔 \(name)"
        }
    }
}

enum SourceScan {
    /// 可掃描的 target 資料夾。
    enum Target {
        case features, core, uiTests, app, featuresTests, iosTests, design

        var folder: URL {
            let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            switch self {
            case .design: return root.appending(path: "src/PurrdrDesign")
            case .features: return root.appending(path: "src/PurrdrFeatures")
            case .core: return root.appending(path: "src/PurrdrCore")
            case .uiTests: return root.appending(path: "tests/PurrdrUITests")
            case .app: return root.appending(path: "src/App")
            case .featuresTests: return root.appending(path: "tests/PurrdrFeaturesTests")
            case .iosTests: return root.appending(path: "tests/PurrdrIOSTests/Tests")
            }
        }
    }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String: [SourceFile]] = [:]
        func files(for key: String, load: () -> [SourceFile]) -> [SourceFile] {
            lock.lock()
            defer { lock.unlock() }
            if let cached = storage[key] { return cached }
            let loaded = load()
            if !loaded.isEmpty { storage[key] = loaded }
            return loaded
        }
    }

    private static let cache = Cache()

    /// 資料夾底下(遞迴,含子資料夾)所有 `.swift`,依路徑排序;同一進程內每個資料夾只讀、只切一次(找不到檔案時不快取)。
    static func files(in folder: URL) -> [SourceFile] {
        cache.files(for: folder.standardizedFileURL.path) { load(folder) }
    }

    private static func load(_ folder: URL) -> [SourceFile] {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        let urls = enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            .sorted { $0.path < $1.path }
        return urls.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { SourceFile(name: url.lastPathComponent, text: $0) }
        }
    }

    /// target 的所有 Swift 檔(掃描結果會快取)。找不到檔案時回空陣列,呼叫端用 `#expect(files.count > n)` 確認掃描有效。
    static func files(_ target: Target) -> [SourceFile] {
        files(in: target.folder)
    }

    static func file(_ name: String, in target: Target = .features) throws -> SourceFile {
        guard let found = files(target).first(where: { $0.name == name }) else { throw SourceScanError.notFound(name) }
        return found
    }

    /// 所有檔案(可排除名稱)裡命中任一 pattern 的位置。
    static func find(_ patterns: [String], in files: [SourceFile], excluding excluded: Set<String> = []) -> [SourceMatch] {
        files.filter { !excluded.contains($0.name) }.flatMap { file in patterns.flatMap { file.matches($0) } }
    }

    /// 違規訊息用:`檔名:行號` 一行一個。
    static func report(_ matches: [SourceMatch]) -> String {
        matches.map(\.location).joined(separator: "\n")
    }
}

enum SourceScanner {
    /// 切 token 與註解。註解不進 token;字串字面值(含多行 `"""`、raw `#"…"#`、插值 `\(…)`)是一個 `.string` token。
    static func scan(_ text: String, wildcards: Bool = false) -> (tokens: [SourceToken], comments: [SourceComment]) {
        let bytes = Array(text.utf8)
        var tokens: [SourceToken] = []
        var comments: [SourceComment] = []
        var line = 1
        var index = 0

        func isIdentifierStart(_ byte: UInt8) -> Bool {
            (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F || byte >= 0x80
                || (wildcards && byte == 0x2A)
        }
        func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }
        func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x0A { line += 1; index += 1; continue }
            if byte == 0x20 || byte == 0x09 || byte == 0x0D { index += 1; continue }
            if byte == 0x2F, index + 1 < bytes.count, bytes[index + 1] == 0x2F {  // //
                var end = index
                while end < bytes.count, bytes[end] != 0x0A { end += 1 }
                var start = index
                while start < end, bytes[start] == 0x2F { start += 1 }
                comments.append(SourceComment(line: line, text: string(start ..< end).trimmingCharacters(in: .whitespaces)))
                index = end
                continue
            }
            if byte == 0x2F, index + 1 < bytes.count, bytes[index + 1] == 0x2A {  // /* */ 可巢狀
                var depth = 0
                var cursor = index
                var commentLine = line
                var current = line
                while cursor < bytes.count {
                    if bytes[cursor] == 0x2F, cursor + 1 < bytes.count, bytes[cursor + 1] == 0x2A { depth += 1; cursor += 2; continue }
                    if bytes[cursor] == 0x2A, cursor + 1 < bytes.count, bytes[cursor + 1] == 0x2F {
                        depth -= 1
                        cursor += 2
                        if depth == 0 { break }
                        continue
                    }
                    if bytes[cursor] == 0x0A { current += 1 }
                    cursor += 1
                }
                comments.append(SourceComment(line: commentLine, text: string(index ..< min(cursor, bytes.count))))
                commentLine = current
                line = current
                index = cursor
                continue
            }
            if byte == 0x22 || byte == 0x23 {  // " 或 #
                var hashes = 0
                var cursor = index
                while cursor < bytes.count, bytes[cursor] == 0x23 { hashes += 1; cursor += 1 }
                if cursor < bytes.count, bytes[cursor] == 0x22 {
                    let startLine = line
                    let result = scanString(bytes, quoteAt: cursor, hashes: hashes, line: &line)
                    tokens.append(SourceToken(kind: .string, text: string(result.content), line: startLine))
                    index = result.end
                    continue
                }
                tokens.append(SourceToken(kind: .punctuation, text: "#", line: line))
                index += 1
                continue
            }
            if isIdentifierStart(byte) {
                var end = index
                while end < bytes.count, isIdentifierStart(bytes[end]) || isDigit(bytes[end]) { end += 1 }
                tokens.append(SourceToken(kind: .identifier, text: string(index ..< end), line: line))
                index = end
                continue
            }
            if isDigit(byte) {
                var end = index
                while end < bytes.count {
                    if isIdentifierStart(bytes[end]) || isDigit(bytes[end]) { end += 1; continue }
                    if bytes[end] == 0x2E, end + 1 < bytes.count, isDigit(bytes[end + 1]) { end += 1; continue }
                    break
                }
                tokens.append(SourceToken(kind: .number, text: string(index ..< end), line: line))
                index = end
                continue
            }
            tokens.append(SourceToken(kind: .punctuation, text: string(index ..< index + 1), line: line))
            index += 1
        }
        return (tokens, comments)
    }

    /// 從開頭引號掃到字串結束(處理 `"""`、raw 的 `#` 數量、跳脫與插值裡的巢狀字串);回傳內文範圍與結束位置。
    private static func scanString(_ bytes: [UInt8], quoteAt start: Int, hashes: Int, line: inout Int) -> (content: Range<Int>, end: Int) {
        var cursor = start
        let multiline = cursor + 2 < bytes.count && bytes[cursor + 1] == 0x22 && bytes[cursor + 2] == 0x22
        cursor += multiline ? 3 : 1
        let contentStart = cursor
        let closingQuotes = multiline ? 3 : 1

        func hasClosing(at position: Int) -> Bool {
            guard position + closingQuotes + hashes <= bytes.count else { return false }
            for offset in 0 ..< closingQuotes where bytes[position + offset] != 0x22 { return false }
            for offset in 0 ..< hashes where bytes[position + closingQuotes + offset] != 0x23 { return false }
            return true
        }

        while cursor < bytes.count {
            let byte = bytes[cursor]
            if hasClosing(at: cursor) {
                return (contentStart ..< cursor, cursor + closingQuotes + hashes)
            }
            if byte == 0x0A { line += 1; cursor += 1; continue }
            if byte == 0x5C {  // 跳脫:`\`(raw 字串要接對應數量的 #)
                var probe = cursor + 1
                var matchedHashes = 0
                while matchedHashes < hashes, probe < bytes.count, bytes[probe] == 0x23 { matchedHashes += 1; probe += 1 }
                guard matchedHashes == hashes, probe < bytes.count else { cursor += 1; continue }
                if bytes[probe] == 0x28 {  // 插值:略過成對小括號,裡面的字串另外掃
                    var depth = 0
                    var inner = probe
                    while inner < bytes.count {
                        let current = bytes[inner]
                        if current == 0x28 { depth += 1 }
                        if current == 0x29 { depth -= 1; if depth == 0 { break } }
                        if current == 0x0A { line += 1 }
                        if current == 0x22 {
                            let nested = scanString(bytes, quoteAt: inner, hashes: 0, line: &line)
                            inner = nested.end
                            continue
                        }
                        inner += 1
                    }
                    cursor = inner + 1
                    continue
                }
                if bytes[probe] == 0x0A { line += 1 }
                cursor = probe + 1
                continue
            }
            cursor += 1
        }
        return (contentStart ..< bytes.count, bytes.count)
    }

    /// pattern token 對原始碼 token:種類相同;identifier 與字串可含 `*` 萬用字元,其餘完全相等。
    static func matches(_ wanted: SourceToken, _ actual: SourceToken) -> Bool {
        guard wanted.kind == actual.kind else { return false }
        if (wanted.kind == .identifier || wanted.kind == .string), wanted.text.contains("*") {
            return glob(Array(wanted.text), Array(actual.text))
        }
        return wanted.text == actual.text
    }

    static func glob(_ pattern: [Character], _ text: [Character]) -> Bool {
        var p = 0, t = 0, star = -1, mark = 0
        while t < text.count {
            if p < pattern.count, pattern[p] == "*" { star = p; mark = t; p += 1 }
            else if p < pattern.count, pattern[p] == text[t] { p += 1; t += 1 }
            else if star >= 0 { p = star + 1; mark += 1; t = mark }
            else { return false }
        }
        while p < pattern.count, pattern[p] == "*" { p += 1 }
        return p == pattern.count
    }

    private static let pairs: [String: String] = ["(": ")", "[": "]", "{": "}"]

    /// 開括號對應的右括號位置(只看同一種括號,字串與註解已不在 token 裡)。
    static func closer(of open: Int, in tokens: [SourceToken]) -> Int? {
        guard let close = pairs[tokens[open].text], tokens[open].kind == .punctuation else { return nil }
        var depth = 0
        for index in open ..< tokens.count where tokens[index].kind == .punctuation {
            if tokens[index].text == tokens[open].text { depth += 1 }
            if tokens[index].text == close { depth -= 1; if depth == 0 { return index } }
        }
        return nil
    }

    /// 右括號對應的左括號位置。
    static func opener(of close: Int, in tokens: [SourceToken]) -> Int? {
        guard let open = pairs.first(where: { $0.value == tokens[close].text })?.key, tokens[close].kind == .punctuation else { return nil }
        var depth = 0
        for index in stride(from: close, through: 0, by: -1) where tokens[index].kind == .punctuation {
            if tokens[index].text == tokens[close].text { depth += 1 }
            if tokens[index].text == open { depth -= 1; if depth == 0 { return index } }
        }
        return nil
    }

    /// 從 `index` 起略過連續的尾隨閉包 `{ … }`,回傳下一個位置。
    static func skipClosures(from index: Int, in tokens: [SourceToken]) -> Int {
        var cursor = index
        while cursor < tokens.count, tokens[cursor].text == "{", tokens[cursor].kind == .punctuation,
              let close = closer(of: cursor, in: tokens) {
            cursor = close + 1
        }
        return cursor
    }
}
