import Testing
@testable import PurrdrFeatures

@Suite("掃到不能用的 QR code")
struct PairingScanProblemTests {
    private static let key = String(repeating: "A", count: 43)
    private static let relayFields = "&rk=\(key)&hf=\(key)&ru=relay.example&ak=\(key)"
    private static let https = "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA"
    private static let relayOnly = "purrdr://pair?address=&code=K7QM-2XPA\(relayFields)"

    private static let betaHTTPS = "purrdr-beta://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA"

    static let httpsCases: [(String, PairingScanProblem)] = [
        (betaHTTPS, .betaApp(offersManualEntry: true)),
        ("purrdr-beta://pair?address=&code=K7QM-2XPA\(relayFields)", .betaApp(offersManualEntry: false)),
        (relayOnly, .relayOnly),
        ("purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net", .unusable),
        ("purrdr://pair?address=&code=K7QM-2XPA", .unusable),
        ("\(https)&tf=broken", .unusable),
        ("https://example.com", .notPairingCode),
        ("purrdr://settings", .notPairingCode),
        ("not a url at all", .notPairingCode),
        ("", .notPairingCode),
    ]

    @Test("HTTPS 流程:每種不能用的內容各有原因", arguments: PairingScanProblemTests.httpsCases)
    func httpsProblems(payload: String, expected: PairingScanProblem) {
        #expect(PairingScanProblem(payload: payload, fallback: .manualEntry) == expected)
    }

    static let relayCases: [(String, PairingScanProblem)] = [
        (betaHTTPS, .betaApp(offersManualEntry: false)),
        ("purrdr://pair?address=&code=K7QM-2XPA", .unusable),
        ("https://example.com", .notPairingCode),
    ]

    @Test("中繼流程沒有手動輸入,Beta 的 QR code 不叫人手動輸入", arguments: PairingScanProblemTests.relayCases)
    func relayProblems(payload: String, expected: PairingScanProblem) {
        #expect(PairingScanProblem(payload: payload, fallback: .close) == expected)
    }

    @Test("能用的 QR code 沒有問題")
    func usableCodes() {
        #expect(PairingScanProblem(payload: Self.https, fallback: .manualEntry) == nil)
        #expect(PairingScanProblem(payload: " \(Self.https)\(Self.relayFields)\n", fallback: .manualEntry) == nil)
        #expect(PairingScanProblem(payload: Self.relayOnly, fallback: .close) == nil)
    }

    @Test("同一個原因只回報一次,之後掃到能用的就採用並收起說明,採用後不再處理")
    func feedbackSequence() {
        var feedback = PairingScanFeedback()
        let accepts: (String) -> Bool = { $0 == Self.https }
        #expect(feedback.receive("https://example.com", fallback: .manualEntry, onScan: accepts) == .problem(.notPairingCode))
        #expect(feedback.receive("https://example.com", fallback: .manualEntry, onScan: accepts) == .unchanged)
        #expect(feedback.problem == .notPairingCode)
        #expect(feedback.receive(Self.relayOnly, fallback: .manualEntry, onScan: accepts) == .problem(.relayOnly))
        #expect(feedback.receive(Self.https, fallback: .manualEntry, onScan: accepts) == .accepted)
        #expect(feedback.problem == nil)
        var asked = false
        #expect(feedback.receive("https://example.com", fallback: .manualEntry) { _ in asked = true; return false } == .unchanged)
        #expect(!asked)
        #expect(feedback.problem == nil)
    }

    @Test("說明與操作記錄都不帶 QR code 的內容")
    func textCarriesNoPayload() {
        for payload in [Self.relayOnly, "purrdr-beta://pair?address=x&code=K7QM-2XPA", "\(Self.https)&tf=broken"] {
            let problem = PairingScanProblem(payload: payload, fallback: .manualEntry)
            #expect(problem != nil)
            #expect(!String(describing: problem).contains("K7QM"))
        }
    }
}
