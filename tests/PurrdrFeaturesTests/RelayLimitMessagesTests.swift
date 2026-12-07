import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 中繼模式額度用完與裝置已滿的畫面文字、分段診斷與自動改走的說明(#980)。
@Suite("中繼模式:提示與診斷")
struct RelayLimitMessagesTests {
    typealias Kind = ConnectionDiagnosis.Segment.Kind
    typealias Status = ConnectionDiagnosis.Segment.Status

    // MARK: - 錯誤說明

    @Test("額度用完:今日暫停、UTC 0:00 恢復")
    func quotaText() {
        let text = HostErrorText.message(for: RelayConnectionError.quotaExhausted, connection: .relay)
        #expect(text.contains("paused for today"))
        #expect(text.contains("0:00 UTC"))
        #expect(HostErrorText.message(for: RelayConnectionError.closed(code: 4429), connection: .relay) == text)
    }

    @Test("裝置已滿:這台主機已有 3 支裝置在連線")
    func deviceLimitText() {
        let text = HostErrorText.message(for: RelayConnectionError.deviceLimit, connection: .relay)
        #expect(text.contains("3 devices"))
    }

    @Test("沒開通:說明已不再開通、改用別的方式連線")
    func notEnabledText() {
        let text = HostErrorText.message(for: RelayConnectionError.notEnabled, connection: .relay)
        #expect(text.contains("isn’t available"))
    }

    @Test("每個中繼錯誤都有自己的說明,不落到通用的「Couldn’t reach this host」")
    func everyRelayErrorHasText() {
        let generic = String(localized: "Couldn’t reach this host. Try again.")
        let errors: [RelayConnectionError] = [
            .quotaExhausted, .deviceLimit, .notEnabled, .pairingInvalid, .overloaded, .unsupportedSuite, .handshakeFailed,
            .closed(code: nil), .closed(code: 1006),
        ]
        for error in errors {
            #expect(HostErrorText.message(for: error, connection: .relay) != generic, "\(error)")
            #expect(HostErrorText.message(for: error) != generic, "\(error)")
        }
    }

    // MARK: - 分段診斷

    @Test("中繼的段落:手機、網路、中繼服務、電腦在中繼上、Purrdr、Agent")
    func relaySegments() {
        let diagnosis = ConnectionDiagnosis(method: .relay, error: RelayConnectionError.handshakeFailed)
        #expect(diagnosis.segments.map(\.kind) == [.phone, .network, .relay, .relayHost, .purrdr, .agents])
        #expect(ConnectionDiagnosis(method: .https, error: HostServiceError.unreachable).segments.map(\.kind)
            == [.phone, .network, .link, .purrdr, .agents])
    }

    private struct Row: Sendable {
        var name: String
        var error: any Error
        var failed: Kind
        var headline: String
        var commands: [String]
    }

    private static let rows: [Row] = [
        Row(name: "額度用完", error: RelayConnectionError.quotaExhausted, failed: .relay, headline: "Relay Mode is paused for today", commands: []),
        Row(name: "4429 關閉", error: RelayConnectionError.closed(code: 4429), failed: .relay, headline: "Relay Mode is paused for today", commands: []),
        Row(name: "裝置已滿", error: RelayConnectionError.deviceLimit, failed: .relay, headline: "This computer already has 3 devices connected", commands: []),
        Row(name: "沒開通", error: RelayConnectionError.notEnabled, failed: .relay, headline: "Relay Mode isn’t turned on for your account", commands: []),
        Row(name: "配對失效", error: RelayConnectionError.pairingInvalid, failed: .relay, headline: "Relay Mode needs to be set up again", commands: []),
        Row(name: "握手失敗", error: RelayConnectionError.handshakeFailed, failed: .relay, headline: "Can’t connect to the relay service", commands: []),
        Row(name: "主機忙碌", error: RelayConnectionError.overloaded, failed: .relayHost, headline: "The computer is busy", commands: []),
        Row(name: "主機不在線", error: HostServiceError.unreachable, failed: .relayHost, headline: "The computer isn’t online", commands: ["purrdr status"]),
        Row(name: "中途斷線", error: HostServiceError.connectionLost, failed: .network, headline: "The connection dropped", commands: []),
    ]

    @Test("每個情境:失敗那段標失敗、前面正常、後面未知;不指向 Tailscale", arguments: rows.map(\.name))
    func relayTable(name: String) throws {
        let row = try #require(Self.rows.first { $0.name == name })
        let diagnosis = ConnectionDiagnosis(method: .relay, error: row.error)
        let kinds = diagnosis.segments.map(\.kind)
        let index = try #require(kinds.firstIndex(of: row.failed))
        for (position, segment) in diagnosis.segments.enumerated() {
            let expected: Status = position < index ? .ok : position == index ? .failed : .unknown
            #expect(segment.status == expected, "\(segment.kind)")
        }
        #expect(diagnosis.headline == row.headline)
        #expect(diagnosis.steps.compactMap(\.command) == row.commands)
        #expect(!diagnosis.steps.contains { $0.text.contains("Tailscale") })
        #expect(!diagnosis.steps.isEmpty)
    }

    @Test("中繼段落有自己的名稱")
    func segmentTitles() {
        let diagnosis = ConnectionDiagnosis(method: .relay, error: RelayConnectionError.quotaExhausted)
        let titles = diagnosis.segments.map(\.title)
        #expect(titles.contains("Purrdr’s relay service"))
        #expect(titles.contains("The computer on the relay"))
    }

    // MARK: - 自動改走的提示

    @Test("從中繼改走別條:額度用完時說今日暫停,並指名改走的方式")
    func switchNoticeForQuota() throws {
        let text = try #require(ConnectionPathSwitchNotice.text(from: .relay, to: .https, reason: RelayConnectionError.quotaExhausted))
        #expect(text.contains("paused for today"))
        #expect(text.contains("HTTPS"))
    }

    @Test("從中繼改走別條:其他原因說連不上中繼")
    func switchNoticeForOtherFailure() throws {
        let text = try #require(ConnectionPathSwitchNotice.text(from: .relay, to: .tailscaleSSH, reason: RelayConnectionError.deviceLimit))
        #expect(!text.contains("paused for today"))
        #expect(text.contains("Tailscale SSH"))
    }

    @Test("不是從中繼換走的,不提示(既有行為不變)")
    func noNoticeWhenNotLeavingRelay() {
        #expect(ConnectionPathSwitchNotice.text(from: .https, to: .tailscaleSSH, reason: SSHConnectionError.timedOut) == nil)
    }
}

/// 後台說沒開通時,中繼模式選項隱藏(#980)。
@MainActor
@Suite("會員:中繼模式被關閉")
struct RelayModeTurnedOffTests {
    let backend = HTTPStub()
    let tokens = InMemoryTokenStore()

    func makeModel() -> MemberModel {
        MemberModel(
            session: MemberSession(
                transport: URLSessionBackendTransport(baseURL: backend.baseURL, session: backend.urlSession), tokenStore: tokens),
            google: GoogleSignIn(configuration: GoogleSignIn.Configuration(clientID: "123-abc.apps.googleusercontent.com")))
    }

    func restoreWithRelayMode() async throws -> MemberModel {
        try tokens.setRefreshToken("refresh-0")
        try tokens.setAccessToken(StoredAccessToken(token: "access-old", expiresAt: Date(timeIntervalSince1970: 0)))
        backend.on("POST", "/v1/sessions/refresh", .json(200, Replies.session(refreshToken: "refresh-1", member: Replies.appleMember)))
        backend.on("GET", "/v1/members/me", .json(200, #"{"member": {"id": "member-1", "identities": [], "relayMode": true}}"#))
        let model = makeModel()
        await model.restore()
        return model
    }

    @Test("開通的會員看得到中繼模式;領憑證被告知沒開通後就隱藏並留下提示旗標")
    func hidesAfterNotEnabled() async throws {
        let model = try await restoreWithRelayMode()
        try #require(model.relayModeAvailable)
        #expect(!model.relayWasTurnedOff)

        model.reportRelayNotEnabled()

        #expect(!model.relayModeAvailable)
        #expect(model.relayWasTurnedOff)
    }
}
