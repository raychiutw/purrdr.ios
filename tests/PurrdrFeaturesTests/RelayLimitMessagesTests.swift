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
        #expect(text.contains("Settings > Hosts"))
        #expect(HostErrorText.message(for: RelayConnectionError.closed(code: 4429), connection: .relay) == text)
    }

    @Test("裝置已滿:這台主機已有 3 支裝置在連線")
    func deviceLimitText() {
        let text = HostErrorText.message(for: RelayConnectionError.deviceLimit, connection: .relay)
        #expect(text.contains("3 devices"))
        #expect(text.contains("Settings > Hosts"))
    }

    @Test("沒綁定:說明中繼模式需要 Cloudflare 帳號、改用別的方式連線")
    func notEnabledText() {
        let text = HostErrorText.message(for: RelayConnectionError.notEnabled, connection: .relay)
        #expect(text.contains("Cloudflare account"))
        #expect(text.contains("Settings > Hosts"))
    }

    @Test("已存中繼主機的身分對不上(握手失敗):說身分和之前記住的不一樣,下一步是移除再重新加入,不提供略過")
    func pinMismatchExplainsIdentityChange() {
        let text = HostErrorText.message(for: RelayConnectionError.handshakeFailed, connection: .relay)
        #expect(text.contains("doesn’t look like the one you added"))
        #expect(text.contains("remove it, then add it again"))
        #expect(!text.localizedCaseInsensitiveContains("skip"))
        #expect(!text.contains("Can’t connect to the relay service"))
    }

    @Test("HTTPS 主機已釘過身分卻不再出示:白話說明可能被重設或降版,下一步是移除再重新加入")
    func missingIdentityExplainsNextStep() {
        let text = HostErrorText.message(for: HostServiceError.hostIdentityMissing(pinned: HostKeyFingerprint(stored: "COBpO4JIzmE5SXJiDiFEv8QW0IgLEE4H3vB2W6wHLww")!), connection: .https)
        #expect(text.contains("older version"))
        #expect(text.contains("remove this host on this device and add it again"))
    }

    @Test("每個中繼錯誤都有自己的說明,不落到通用的「Couldn’t reach this host」")
    func everyRelayErrorHasText() {
        let generic = String(localized: "Couldn’t reach this host. Try again.")
        let errors: [RelayConnectionError] = [
            .quotaExhausted, .deviceLimit, .notEnabled, .pairingInvalid, .overloaded, .unsupportedSuite, .unsupportedResumeVersion, .handshakeFailed,
            .closed(code: nil), .closed(code: 1006),
        ]
        for error in errors {
            #expect(HostErrorText.message(for: error, connection: .relay) != generic, "\(error)")
            #expect(HostErrorText.message(for: error) != generic, "\(error)")
        }
    }

    @Test("說明與診斷出自同一份來源:說明含診斷的 headline 與每一步")
    func messageAndDiagnosisShareOneSource() {
        let errors: [RelayConnectionError] = [
            .quotaExhausted, .deviceLimit, .notEnabled, .pairingInvalid, .overloaded, .unsupportedSuite, .unsupportedResumeVersion, .handshakeFailed,
            .closed(code: nil), .closed(code: 4429),
        ]
        for error in errors {
            let guidance = HostErrorText.relayGuidance(error)
            let message = HostErrorText.message(for: error, connection: .relay)
            let diagnosis = ConnectionDiagnosis(method: .relay, error: error)
            #expect(diagnosis.headline == guidance.headline, "\(error)")
            #expect(diagnosis.steps.map(\.text) == guidance.steps, "\(error)")
            #expect(message.contains(guidance.headline), "\(error)")
            for step in guidance.steps { #expect(message.contains(step), "\(error)") }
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
        Row(name: "裝置已滿", error: RelayConnectionError.deviceLimit, failed: .relay, headline: "This host already has 3 devices connected", commands: []),
        Row(name: "沒綁定", error: RelayConnectionError.notEnabled, failed: .relay, headline: "Relay Mode needs your Cloudflare account", commands: []),
        Row(name: "配對失效", error: RelayConnectionError.pairingInvalid, failed: .relay, headline: "Relay Mode needs to be set up again", commands: []),
        Row(name: "握手失敗", error: RelayConnectionError.handshakeFailed, failed: .relay, headline: "This host doesn’t look like the one you added", commands: []),
        Row(name: "續傳版本太舊", error: RelayConnectionError.unsupportedResumeVersion, failed: .relay, headline: "Purrdr is too old for Relay Mode with this host", commands: []),
        Row(name: "主機忙碌", error: RelayConnectionError.overloaded, failed: .relayHost, headline: "The host is busy", commands: []),
        Row(name: "主機不在線", error: HostServiceError.unreachable, failed: .relayHost, headline: "The host isn’t online", commands: ["purrdr status"]),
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

    @Test("三種限制的下一步都指向主機設定,不說自動改用別的連線")
    func limitStepsPointToHostSettings() {
        let errors: [RelayConnectionError] = [.quotaExhausted, .deviceLimit, .notEnabled]
        for error in errors {
            let diagnosis = ConnectionDiagnosis(method: .relay, error: error)
            #expect(diagnosis.steps.contains { $0.text.contains("Settings > Hosts") }, "\(error)")
            #expect(!diagnosis.steps.contains { $0.text.contains("instead") })
        }
    }

    @Test("中繼段落有自己的名稱")
    func segmentTitles() {
        let diagnosis = ConnectionDiagnosis(method: .relay, error: RelayConnectionError.quotaExhausted)
        let titles = diagnosis.segments.map(\.title)
        #expect(titles.contains("Purrdr’s relay service"))
        #expect(titles.contains("The host on the relay"))
    }

    // MARK: - 重連退避沿用冷卻

    private static let tenAM = Date(timeIntervalSince1970: 1_796_637_600)

    @Test("額度用完:重連退避等到下一個 UTC 0:00,不持續重撥")
    func backoffWaitsForQuota() {
        let wait = HostUpdates.backoff(afterFailures: 1, error: RelayConnectionError.quotaExhausted, now: Self.tenAM)
        #expect(wait == .seconds(14 * 3600))
        let closed = HostUpdates.backoff(afterFailures: 9, error: RelayConnectionError.closed(code: 4429), now: Self.tenAM)
        #expect(closed == .seconds(14 * 3600))
    }

    @Test("裝置已滿 300 秒、沒開通 1 小時;其他錯誤維持原本的指數退避")
    func backoffForOtherLimits() {
        #expect(HostUpdates.backoff(afterFailures: 1, error: RelayConnectionError.deviceLimit, now: Self.tenAM) == .seconds(300))
        #expect(HostUpdates.backoff(afterFailures: 1, error: RelayConnectionError.notEnabled, now: Self.tenAM) == .seconds(3600))
        #expect(HostUpdates.backoff(afterFailures: 1, error: HostServiceError.unreachable, now: Self.tenAM) == .seconds(1))
        #expect(HostUpdates.backoff(afterFailures: 3, error: nil, now: Self.tenAM) == .seconds(4))
        #expect(HostUpdates.backoff(afterFailures: 20, error: HostServiceError.unreachable, now: Self.tenAM) == .seconds(30))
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
        backend.on("GET", "/v1/members/me", .json(200, #"{"member": {"id": "member-1", "identities": []}}"#))
        let model = makeModel()
        await model.restore()
        model.relayBinding = RelayBindingModel(
            backend: FakeBinding(binding: RelayBinding(accountID: "0123456789abcdef0123456789abcdef", relayURL: "wss://purrdr-relay.mysub.workers.dev", relayVersion: "1.1.0", updatedDeviceID: "device-9")),
            tokens: InMemoryRelayTokenStore(), transport: FakeRoutes([:]), artifact: nil, backendURL: "https://api.purrdr.test", deviceID: { "device-1" })
        await model.foregroundChanged(isActive: true)
        return model
    }

    @Test("已綁定的會員看得到中繼模式;領憑證被告知不能用後就隱藏並留下提示旗標")
    func hidesAfterNotEnabled() async throws {
        let model = try await restoreWithRelayMode()
        try #require(model.relayModeAvailable)
        #expect(!model.relayWasTurnedOff)

        model.reportRelayNotEnabled()

        #expect(!model.relayModeAvailable)
        #expect(model.relayWasTurnedOff)
    }
}
