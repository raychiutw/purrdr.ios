import Foundation
import PurrdrCore

/// Demo 主機的變更頁(#310):ledger 的工作目錄是 git repo,改了 CSV 匯出、加了測試、刪了一個範例檔;其他資料夾不是 repo。
/// 由主機服務傳輸的 `git.status`／`git.diff` 回應(#783,不再回應 SSH 的 git 腳本)。
enum DemoGitChanges {
    static let repository = "/Users/demo/ledger"

    static let status = GitWorkingTreeStatus(branch: "master", files: [
        GitChange(path: "Fixtures/draft.csv", kind: .deleted),
        GitChange(path: "Sources/CSVExport.swift", kind: .modified),
        GitChange(path: "Tests/CSVQuotingTests.swift", kind: .added),
    ])

    /// 每個檔案的差異:像真的主機服務(`git_changes.rs`),只有 `@@` hunk、沒有檔頭。
    static let diffs: [String: String] = [
        "Sources/CSVExport.swift": """
            @@ -38,7 +38,9 @@ struct CSVExport {
                 }

                 func field(_ value: String) -> String {
            -        return value
            +        let needsQuote: (Character) -> Bool = { $0 == "," || $0 == "\\"" || $0 == "\\n" }
            +        guard value.contains(where: needsQuote) else { return value }
            +        return "\\"" + value.replacing("\\"", with: "\\"\\"") + "\\""
                 }

                 func row(_ values: [String]) -> String {

            """,
        "Tests/CSVQuotingTests.swift": """
            @@ -0,0 +1,12 @@
            +import Testing
            +@testable import Ledger
            +
            +struct CSVQuotingTests {
            +    @Test func plainFieldIsUnchanged() {
            +        #expect(CSVExport().field("coffee") == "coffee")
            +    }
            +
            +    @Test func commaIsQuoted() {
            +        #expect(CSVExport().field("tea, milk") == "\\"tea, milk\\"")
            +    }
            +}

            """,
        "Fixtures/draft.csv": """
            @@ -1,3 +0,0 @@
            -date,item,amount
            -2026-11-02,coffee,3.20
            -2026-11-03,bus,1.80

            """,
    ]

    /// 送出評論後又被 Agent 改過的檔案。
    static let editedAgainPath = "Sources/CSVExport.swift"

    static func isInRepository(_ cwd: String) -> Bool {
        cwd == repository || cwd.hasPrefix(repository + "/")
    }
}
