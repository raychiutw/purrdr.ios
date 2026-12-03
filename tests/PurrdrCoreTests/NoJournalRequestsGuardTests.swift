import Foundation
import Testing

/// 事件日誌移除的守門(#820、ADR-0024):主機服務不再有 `journal.*`,app 不能再送出或處理任何一個。
/// 協定同步產生的 `HostServiceProtocol.swift` 在主機刪除後才會移除型別,不在掃描範圍;只擋「送出請求」與日誌型別,不擋回應路由的窮舉。
@Suite("事件日誌守門", .timeLimit(.minutes(1)))
struct NoJournalRequestsGuardTests {
    private static let generatedFiles: Set<String> = ["HostServiceProtocol.swift"]
    private static let patterns = [
        #""journal\.(read|status|set_retention|clear)"#,
        #"\.journal(Read|Status|SetRetention|Clear)\("#,
        #"\b(JournalReading|JournalState|JournalRetention|ConversationReplica\w*|readJournal)\b"#,
    ]

    private static var sourceRoot: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "src")
    }

    @Test("src 沒有任何 journal.* 請求、回應或型別")
    func noJournalRequestsInSources() throws {
        let files = try #require(FileManager.default.enumerator(at: Self.sourceRoot, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" && !Self.generatedFiles.contains(file.lastPathComponent) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for pattern in Self.patterns where text.range(of: pattern, options: .regularExpression) != nil {
                offenders.append("\(file.lastPathComponent): \(pattern)")
            }
        }
        #expect(offenders.isEmpty, "仍有事件日誌的使用:\(offenders)")
    }
}
