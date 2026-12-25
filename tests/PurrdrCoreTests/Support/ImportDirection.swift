import Foundation

/// 依賴方向檢查(#1674)用的兩個小解析器:`Package.swift` 宣告的 target 與直接依賴,以及原始碼的 `import`。
/// 不跑 `swift` 指令;看不懂的寫法一律丟錯,不默默放過。
enum ImportDirection {
    struct Target: Equatable {
        let name: String
        let path: String
        /// 宣告的直接依賴名稱(target 名稱,或外部套件的產品名稱;本專案兩者都等於 module 名稱)。
        let dependencies: Set<String>
    }

    struct Violation: Equatable, CustomStringConvertible {
        let file: String
        let line: Int
        let target: String
        let module: String

        var description: String {
            "\(file):\(line) target \(target) import \(module),但 Package.swift 沒有宣告這個直接依賴"
        }
    }

    struct Unsupported: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// 作業系統 SDK 與工具鏈提供的 module,不用在 `Package.swift` 宣告。用到清單外的系統 framework 時加在這裡;
    /// 套件的 module 不能放進來(有測試擋)。
    static let systemModules: Set<String> = [
        "AVFoundation", "AVKit", "Accessibility", "ActivityKit", "AppKit", "AuthenticationServices", "Charts",
        "CoreGraphics", "CoreText", "CoreTransferable", "CryptoKit", "Darwin", "Dispatch", "Foundation",
        "FoundationEssentials", "FoundationNetworking", "ImageIO", "JavaScriptCore", "LocalAuthentication",
        "MetricKit", "Network", "Observation", "Photos", "PhotosUI", "QuickLook", "SQLite3", "Security", "StoreKit",
        "Swift", "SwiftUI", "Synchronization", "Testing", "UIKit", "UniformTypeIdentifiers", "UserNotifications",
        "VisionKit", "WebKit", "WidgetKit", "XCTest", "os",
    ]

    static func violations(of target: Target, file: String, source: String) throws -> [Violation] {
        let found: [(module: String, line: Int)]
        do {
            found = try imports(in: source)
        } catch let error as Unsupported {
            throw Unsupported("\(file): \(error.description)")
        }
        return found.compactMap { found in
            let module = found.module
            guard module != target.name, !target.dependencies.contains(module), !systemModules.contains(module) else {
                return nil
            }
            return Violation(file: file, line: found.line, target: target.name, module: module)
        }
    }

    /// `directory` 本身或底下指向資料夾的符號連結(相對路徑)。掃描不會走進去,裡面的 import 檢查不到。
    static func symlinkedDirectories(under directory: URL) throws -> [String] {
        let manager = FileManager.default
        func isLinkedDirectory(_ path: String) -> Bool {
            var isDirectory: ObjCBool = false
            return (try? manager.destinationOfSymbolicLink(atPath: path)) != nil
                && manager.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        if isLinkedDirectory(directory.path) { return ["."] }
        return try manager.subpathsOfDirectory(atPath: directory.path)
            .filter { isLinkedDirectory(directory.appending(path: $0).path) }
            .sorted()
    }

    // MARK: - import 宣告

    /// 所有 `import` 的頂層 module 與行號。`#if` 不判斷條件,每個分支都算(比編譯器嚴:另一個平台的 import 也要宣告)。
    static func imports(in source: String) throws -> [(module: String, line: Int)] {
        // 會讓 `import` 不是宣告的只有:區塊註解、多行字串,以及同一行有 `;`(可能在註解或字串裡)。都沒有的檔案不必逐字掃。
        let needsBlanking = source.containsBytes("/*") || source.containsBytes("\"\"\"")
            || source.byteLines.contains { $0.containsBytes("import") && $0.containsBytes(";") }
        let code = needsBlanking ? try blankingNonCode(source) : source
        var found: [(module: String, line: Int)] = []
        for (index, line) in code.byteLines.enumerated() where line.containsBytes("import") {
            for statement in line.split(separator: ";") {
                if let module = try importedModule(statement: statement, line: index + 1) { found.append((module, index + 1)) }
            }
        }
        return found
    }

    private static let modifiers: Set<Substring> = ["public", "package", "internal", "private", "fileprivate"]
    private static let kinds: Set<Substring> = [
        "struct", "class", "enum", "protocol", "typealias", "func", "var", "let", "actor", "macro",
    ]

    private static func importedModule(statement: Substring, line: Int) throws -> String? {
        var rest = statement.drop(while: \.isWhitespace)
        // 前置的屬性(含 `@_spi(Name)` 這類帶括號的)與存取層級。
        while true {
            if rest.first == "@" {
                rest = rest.dropFirst().drop { $0.isLetter || $0.isNumber || $0 == "_" }
                if rest.first == "(" { rest = rest.drop { $0 != ")" }.dropFirst() }
            } else if let word = rest.split(whereSeparator: \.isWhitespace).first, modifiers.contains(word) {
                rest = rest.dropFirst(word.count)
            } else {
                break
            }
            rest = rest.drop(while: \.isWhitespace)
        }
        var words = rest.split(whereSeparator: \.isWhitespace)
        guard words.first == "import" else { return nil }
        words.removeFirst()
        if let first = words.first, kinds.contains(first) { words.removeFirst() }
        // module 名寫在下一行是合法的 Swift,這裡只看單行:讀不到名稱就丟錯,不默默放行。
        guard let name = words.first, !name.hasPrefix("//"), !name.hasPrefix("/*") else {
            throw Unsupported("第 \(line) 行的 import 後面沒有 module 名稱,請寫在同一行")
        }
        let module = name.drop { $0 == "`" }.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        return module.isEmpty ? nil : String(module)
    }

    /// 把註解與字串內容換成空白(換行保留)。區塊註解或字串沒有結束時丟錯。
    static func blankingNonCode(_ source: String) throws -> String {
        var scanner = Blanker(bytes: Array(source.utf8))
        try scanner.code(untilClosingParenthesis: false)
        return String(decoding: scanner.bytes, as: UTF8.self)
    }

    private struct Blanker {
        var bytes: [UInt8]
        var index = 0

        private func byte(_ offset: Int = 0) -> UInt8 {
            index + offset < bytes.count ? bytes[index + offset] : 0
        }

        private mutating func blank(_ count: Int = 1) {
            for _ in 0..<count where index < bytes.count {
                if bytes[index] != UInt8(ascii: "\n") { bytes[index] = UInt8(ascii: " ") }
                index += 1
            }
        }

        mutating func code(untilClosingParenthesis: Bool) throws {
            var depth = 0
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "/") where byte(1) == UInt8(ascii: "/"):
                    while index < bytes.count, bytes[index] != UInt8(ascii: "\n") { blank() }
                case UInt8(ascii: "/") where byte(1) == UInt8(ascii: "*"):
                    try blockComment()
                case UInt8(ascii: "\""):
                    try string(hashes: 0)
                case UInt8(ascii: "#"):
                    var hashes = 1
                    while byte(hashes) == UInt8(ascii: "#") { hashes += 1 }
                    index += hashes
                    if byte() == UInt8(ascii: "\"") { try string(hashes: hashes) }
                case UInt8(ascii: "("):
                    depth += 1
                    index += 1
                case UInt8(ascii: ")"):
                    if untilClosingParenthesis, depth == 0 { return }
                    depth -= 1
                    index += 1
                default:
                    index += 1
                }
            }
        }

        private mutating func blockComment() throws {
            var depth = 0
            repeat {
                if byte() == UInt8(ascii: "/"), byte(1) == UInt8(ascii: "*") {
                    depth += 1
                    blank(2)
                } else if byte() == UInt8(ascii: "*"), byte(1) == UInt8(ascii: "/") {
                    depth -= 1
                    blank(2)
                } else if index < bytes.count {
                    blank()
                } else {
                    throw Unsupported("區塊註解沒有結束")
                }
            } while depth > 0
        }

        /// `index` 停在開頭的引號;`hashes` 是 raw string 的 `#` 數。
        private mutating func string(hashes: Int) throws {
            let quote = UInt8(ascii: "\"")
            let multiline = byte(1) == quote && byte(2) == quote
            let quotes = multiline ? 3 : 1
            blank(quotes)
            func matchesHashes(_ offset: Int) -> Bool {
                (0..<hashes).allSatisfy { byte(offset + $0) == UInt8(ascii: "#") }
            }
            while index < bytes.count {
                if (0..<quotes).allSatisfy({ byte($0) == quote }), matchesHashes(quotes) {
                    blank(quotes + hashes)
                    return
                }
                if byte() == UInt8(ascii: "\\"), matchesHashes(1) {
                    blank(1 + hashes)
                    if byte() == UInt8(ascii: "(") {
                        blank()
                        try code(untilClosingParenthesis: true)
                    }
                    blank()
                } else if byte() == UInt8(ascii: "\n"), !multiline {
                    // 單行字串不跨行;走到這裡多半是正規式字面值裡的引號,就此結束,不吃掉後面的行。
                    return
                } else {
                    blank()
                }
            }
            throw Unsupported("字串沒有結束")
        }
    }

    // MARK: - Package.swift

    static func targets(inManifest manifest: String) throws -> [Target] {
        var parser = ManifestParser(tokens: try tokens(of: manifest))
        // 只讀 `Package(…)` 裡的字面值;之後用 `package.targets` 追加或修改的依賴讀不到。
        if zip(parser.tokens, parser.tokens.dropFirst()).contains(where: { $0 == (.symbol("."), .word("targets")) }) {
            throw Unsupported("Package.swift 在 Package(…) 之外又存取 .targets,請把 target 與依賴直接寫在 Package(…) 裡")
        }
        guard let start = parser.tokens.indices.dropLast().first(where: {
            parser.tokens[$0] == .word("Package") && parser.tokens[$0 + 1] == .symbol("(")
        }) else { throw Unsupported("找不到 Package(…)") }
        parser.index = start
        guard case .call(_, let arguments) = try parser.expression(),
            case .array(let declared)? = arguments.first(where: { $0.label == "targets" })?.value
        else { throw Unsupported("Package(…) 沒有 targets 陣列") }
        return try declared.map(target(from:))
    }

    private static func target(from value: Value) throws -> Target {
        let supported: Set<String> = ["target", "testTarget", "executableTarget", "macro"]
        guard case .call(let kind, let arguments) = value, supported.contains(kind) else {
            throw Unsupported("看不懂的 target 宣告:\(value)")
        }
        func argument(_ label: String) -> Value? { arguments.first { $0.label == label }?.value }
        guard case .string(let name)? = argument("name") else { throw Unsupported("target 沒有字面值的 name") }
        guard case .string(let path)? = argument("path") else { throw Unsupported("target \(name) 沒有字面值的 path") }
        var dependencies: Set<String> = []
        if let declared = argument("dependencies") {
            guard case .array(let elements) = declared else { throw Unsupported("target \(name) 的 dependencies 不是陣列字面值") }
            for element in elements {
                switch element {
                case .string(let dependency):
                    dependencies.insert(dependency)
                case .call(let form, let arguments) where ["product", "target", "byName"].contains(form):
                    guard case .string(let dependency)? = arguments.first(where: { $0.label == "name" })?.value else {
                        throw Unsupported("target \(name) 的 .\(form) 沒有字面值的 name")
                    }
                    dependencies.insert(dependency)
                default:
                    throw Unsupported("target \(name) 有看不懂的依賴寫法:\(element)")
                }
            }
        }
        return Target(name: name, path: path, dependencies: dependencies)
    }

    enum Token: Equatable {
        case word(String)
        case string(String)
        case symbol(Character)
    }

    indirect enum Value {
        case string(String)
        case array([Value])
        case call(String, [(label: String?, value: Value)])
        case other
    }

    /// 只處理 `Package.swift` 用得到的註解與字串;巢狀註解、跳脫字元、多行字串會切錯,遇到就丟錯,不猜。
    private static func tokens(of source: String) throws -> [Token] {
        var tokens: [Token] = []
        var rest = Substring(source)
        while let character = rest.first {
            if rest.hasPrefix("//") {
                rest = rest.drop { !$0.isNewline }
            } else if rest.hasPrefix("/*") {
                guard let end = rest.range(of: "*/"), !rest[..<end.lowerBound].dropFirst(2).contains("/*") else {
                    throw Unsupported("Package.swift 只支援有結束、沒有巢狀的區塊註解")
                }
                rest = rest[end.upperBound...]
            } else if character == "\"" {
                let body = rest.dropFirst().prefix { $0 != "\"" }
                guard !rest.hasPrefix("\"\"\""), !body.contains("\\") else {
                    throw Unsupported("Package.swift 只支援單行、沒有跳脫字元的字串")
                }
                tokens.append(.string(String(body)))
                rest = rest.dropFirst(body.count + 2)
            } else if character.isLetter || character.isNumber || character == "_" {
                let word = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
                tokens.append(.word(String(word)))
                rest = rest.dropFirst(word.count)
            } else {
                if !character.isWhitespace { tokens.append(.symbol(character)) }
                rest = rest.dropFirst()
            }
        }
        return tokens
    }

    /// 只認得陣列、字串與呼叫;其他運算式整段跳到同一層的 `,`、`)`、`]`,回報 `.other`。
    private struct ManifestParser {
        let tokens: [Token]
        var index = 0

        private var current: Token? { index < tokens.count ? tokens[index] : nil }

        private mutating func take(_ token: Token) -> Bool {
            guard current == token else { return false }
            index += 1
            return true
        }

        mutating func expression() throws -> Value {
            var value: Value
            switch current {
            case .string(let text):
                index += 1
                value = .string(text)
            case .symbol("["):
                index += 1
                value = .array(try list(until: "]").map(\.value))
            default:
                _ = take(.symbol("."))
                if case .word(let name)? = current, index + 1 < tokens.count, tokens[index + 1] == .symbol("(") {
                    index += 2
                    value = .call(name, try list(until: ")"))
                } else {
                    value = .other
                }
            }
            // 後面還接著東西(`+`、`..<`、成員存取):整個運算式視為看不懂。
            var depth = 0
            while let token = current {
                if depth == 0, [.symbol(","), .symbol(")"), .symbol("]")].contains(token) { break }
                if token == .symbol("(") || token == .symbol("[") { depth += 1 }
                if token == .symbol(")") || token == .symbol("]") { depth -= 1 }
                value = .other
                index += 1
            }
            return value
        }

        private mutating func list(until close: Character) throws -> [(label: String?, value: Value)] {
            var elements: [(label: String?, value: Value)] = []
            while !take(.symbol(close)) {
                guard current != nil else { throw Unsupported("括號沒有結束") }
                var label: String?
                if case .word(let name)? = current, index + 1 < tokens.count, tokens[index + 1] == .symbol(":") {
                    label = name
                    index += 2
                }
                elements.append((label, try expression()))
                _ = take(.symbol(","))
            }
            return elements
        }
    }
}
