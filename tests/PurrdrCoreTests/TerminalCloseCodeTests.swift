import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 共用案例 `terminal-close-cases.json`(purrdr.host#350、purrdr.ios#1412):
/// (1) 測試替身主機的分類與案例一致;(2) app 把主機給的 code 對應成 `TerminalCloseReason`,不看原文。
@Suite("Pane 終端機結束原因碼:共用案例", .timeLimit(.minutes(1)))
struct TerminalCloseCodeTests {
    private static func load() throws -> [String: Any] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/terminal-close-cases.json")
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private static func appReason(_ expected: String) -> TerminalCloseReason {
        TerminalCloseReason(code: HostServiceProtocol.PaneTerminalCloseCode(rawValue: expected), hostAdvertisesCodes: true)
    }

    @Test("closed 案例:替身主機分類等於期望,app 對應的結果依 code")
    func closedCases() throws {
        let cases = try #require(try Self.load()["cases"] as? [[String: Any]])
        #expect(cases.count >= 15)
        for item in cases {
            let name = item["name"] as? String ?? ""
            let expected = try #require(item["expected"] as? String)
            let code = HostSideTerminalClose.code(closedReason: item["reason"] as? String)
            #expect(code.rawValue == expected, "\(name)")
            let reason = Self.appReason(expected)
            switch expected {
            case "detached": #expect(reason == .detached, "\(name)")
            case "taken_over": #expect(reason == .takenOver, "\(name)")
            case "already_attached": #expect(reason == .alreadyAttached, "\(name)")
            case "not_found": #expect(reason == .notFound, "\(name)")
            case "exited": #expect(reason == .exited, "\(name)")
            default: #expect(reason == .unknown, "\(name)")
            }
        }
    }

    @Test("failed 案例:替身主機分類等於期望,herdr_not_installed 對應成 herdrNotInstalled")
    func failedCases() throws {
        let cases = try #require(try Self.load()["failed_cases"] as? [[String: Any]])
        #expect(cases.count >= 5)
        for item in cases {
            let name = item["name"] as? String ?? ""
            let expected = try #require(item["expected"] as? String)
            #expect(HostSideTerminalClose.code(failedStderr: item["stderr"] as? String ?? "").rawValue == expected, "\(name)")
            let reason = Self.appReason(expected)
            #expect(reason == (expected == "herdr_not_installed" ? .herdrNotInstalled : .unknown), "\(name)")
        }
    }

    @Test("不認得的新 code 與缺席的 code:unknown;主機明確沒宣告能力:請更新主機服務")
    func unrecognizedAndMissing() {
        #expect(TerminalCloseReason(code: .unrecognized, hostAdvertisesCodes: true) == .unknown)
        #expect(TerminalCloseReason(code: nil, hostAdvertisesCodes: nil) == .unknown)
        #expect(TerminalCloseReason(code: nil, hostAdvertisesCodes: true) == .unknown)
        #expect(TerminalCloseReason(code: nil, hostAdvertisesCodes: false) == .hostUpdateRequired)
    }

    @Test("unknown 記診斷類別,其餘不記")
    func unknownIsReported() {
        #expect(UnknownInterpretation.kinds(closing: .unknown) == [.paneTerminalClose])
        #expect(UnknownInterpretation.kinds(closing: .detached).isEmpty)
        #expect(UnknownInterpretation.kinds(closing: .hostUpdateRequired).isEmpty)
    }
}
