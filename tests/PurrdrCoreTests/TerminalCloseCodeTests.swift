import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 共用案例 `terminal-close-cases.json`(purrdr.host#350、purrdr.ios#1412):
/// (1) 測試替身主機的分類與案例一致;(2) app 把主機給的 code 對應成 `TerminalCloseReason`／`TerminalFailureReason`,不看原文。
@Suite("Pane 終端機結束原因碼:共用案例", .timeLimit(.minutes(1)))
struct TerminalCloseCodeTests {
    struct ClosedCase: Sendable, CustomTestStringConvertible {
        let name: String
        let reason: String
        let expected: String
        var testDescription: String { name }
    }

    struct FailedCase: Sendable, CustomTestStringConvertible {
        let name: String
        let stderr: String
        let expected: String
        var testDescription: String { name }
    }

    private static func load(_ key: String) -> [[String: Any]] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/terminal-close-cases.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cases = root[key] as? [[String: Any]] else { return [] }
        return cases
    }

    static let closedCases: [ClosedCase] = load("cases").map {
        ClosedCase(name: $0["name"] as? String ?? "", reason: $0["reason"] as? String ?? "", expected: $0["expected"] as? String ?? "")
    }

    static let failedCases: [FailedCase] = load("failed_cases").map {
        FailedCase(name: $0["name"] as? String ?? "", stderr: $0["stderr"] as? String ?? "", expected: $0["expected"] as? String ?? "")
    }

    @Test("案例檔有讀到")
    func casesLoaded() {
        #expect(Self.closedCases.count >= 15)
        #expect(Self.failedCases.count >= 5)
    }

    @Test("closed:替身主機分類等於期望,app 對應的結果依 code", arguments: closedCases)
    func closed(item: ClosedCase) {
        let code = HostSideTerminalClose.code(closedReason: item.reason)
        #expect(code.rawValue == item.expected)
        let expected: TerminalCloseReason = switch item.expected {
        case "detached": .detached
        case "taken_over": .takenOver
        case "already_attached": .alreadyAttached
        case "not_found": .notFound
        case "exited": .exited
        default: .unknown
        }
        #expect(TerminalCloseReason(code: code, hostAdvertisesCodes: true) == expected)
    }

    @Test("failed:替身主機分類等於期望,herdr_not_installed 對應成 herdrNotInstalled", arguments: failedCases)
    func failed(item: FailedCase) {
        let code = HostSideTerminalClose.code(failedStderr: item.stderr)
        #expect(code.rawValue == item.expected)
        let expected: TerminalFailureReason = item.expected == "herdr_not_installed" ? .herdrNotInstalled : .unknown
        #expect(TerminalFailureReason(code: code, hostAdvertisesCodes: true) == expected)
    }

    @Test("不認得的新 code 與缺席的 code:unknown;主機明確沒宣告能力:請更新主機服務")
    func unrecognizedAndMissing() {
        #expect(TerminalCloseReason(code: .unrecognized, hostAdvertisesCodes: true) == .unknown)
        #expect(TerminalCloseReason(code: nil, hostAdvertisesCodes: nil) == .unknown)
        #expect(TerminalCloseReason(code: nil, hostAdvertisesCodes: true) == .unknown)
        #expect(TerminalCloseReason(code: nil, hostAdvertisesCodes: false) == .hostUpdateRequired)
        #expect(TerminalFailureReason(code: .unrecognized, hostAdvertisesCodes: true) == .unknown)
        #expect(TerminalFailureReason(code: nil, hostAdvertisesCodes: false) == .hostUpdateRequired)
    }

    @Test("closed 收到只屬於 failed 的 herdr_not_installed(主機不該送):unknown")
    func closedNeverReportsHerdrMissing() {
        #expect(TerminalCloseReason(code: .herdrNotInstalled, hostAdvertisesCodes: true) == .unknown)
    }

    @Test("unknown 記診斷類別,其餘不記")
    func unknownIsReported() {
        #expect(UnknownInterpretation.kinds(closing: .unknown) == [.paneTerminalClose])
        #expect(UnknownInterpretation.kinds(closing: .detached).isEmpty)
        #expect(UnknownInterpretation.kinds(closing: .hostUpdateRequired).isEmpty)
        #expect(UnknownInterpretation.kinds(failure: .unknown) == [.paneTerminalClose])
        #expect(UnknownInterpretation.kinds(failure: .herdrNotInstalled).isEmpty)
    }
}
