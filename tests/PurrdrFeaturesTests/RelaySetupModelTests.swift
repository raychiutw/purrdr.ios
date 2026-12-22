import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

@testable import PurrdrFeatures

/// 第一台主機的中繼引導(purrdr.ios#1330、purrdr.host#329):選中繼服務 → 產生設定碼 → 掃主機的配對 QR → 主機終端機核准 → 存下主機與 app 金鑰。
/// 沒有 Cloudflare 權杖的手機也能走完掃 QR 配對這一段。
@MainActor
@Suite("中繼模式引導:model")
struct RelaySetupModelTests {
    static let accountID = "0123456789abcdef0123456789abcdef"
    static let relayURL = "wss://purrdr-relay.mysub.workers.dev"
    static let appKey = String(repeating: "7a", count: 32)
    static let pairingAppKey = String(repeating: "ef", count: 32)

    struct NoCloudflare: CloudflareTransport {
        func send(_ request: CloudflareRequest) async throws -> CloudflareResponse { throw CancellationError() }
    }

    final class Saved {
        var hosts: [(host: HostConfiguration, token: String, appKey: String)] = []
    }

    struct Parts {
        var setup: RelaySetupModel
        var binding: RelayBindingModel
        var pairing: FakeRelayPairing
        var saved: Saved
    }

    static func makeParts(services: [RelayService] = [RelayService(accountID: accountID, relayURL: relayURL, version: "2.0.0")]) -> Parts {
        let store = InMemoryRelayServiceStore()
        for service in services { store.upsert(service) }
        let binding = RelayBindingModel(services: store, tokens: InMemoryRelayTokenStore(), transport: NoCloudflare(), artifact: nil)
        binding.load()
        let fake = FakeRelayPairing()
        let saved = Saved()
        let pairing = RelayPairingModel(
            deviceName: "Ray 的 iPhone", pair: { invitation, name, onKey in fake.pair(invitation, name, onKey) },
            saveHost: { host, token, appKey, _ in saved.hosts.append((host, token, appKey)) }, sleep: { _ in })
        return Parts(setup: RelaySetupModel(binding: binding, pairing: pairing), binding: binding, pairing: fake, saved: saved)
    }

    static func invitationLink(roomID: String, relayURL: String = "https%3A%2F%2Fpurrdr-relay.mysub.workers.dev") -> String {
        "purrdr://pair?address=&code=K7QM-2XPA&relay_key_hash=\(roomID)&host_fingerprint=\(String(repeating: "cd", count: 32))"
            + "&relay_url=\(relayURL)&pairing_app_key=\(pairingAppKey)"
    }

    // MARK: - 從掃 QR 回頭(實機:掃描那一步回不去,只能重開 app)

    @Test("掃 QR 時按返回:回到顯示設定碼,是新的設定碼(舊的已丟掉),掃描中的配對中斷")
    func backFromScanningShowsANewSetupCode() throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()
        let firstRoom = try #require(parts.setup.setupCode?.roomID)
        parts.setup.beginScanning()
        #expect(parts.setup.step == .scanning)
        #expect(parts.setup.setupCode == nil)

        parts.setup.backFromScanning()

        #expect(parts.setup.step == .showCode)
        let newRoom = try #require(parts.setup.setupCode?.roomID)
        #expect(newRoom != firstRoom, "舊設定碼的金鑰已丟掉,回來得到新的")
        #expect(parts.setup.pairing.phase == .idle)
    }

    @Test("「我的主機已經設定好了」直接掃 QR 時按返回:回到選中繼服務(沒有設定碼可回)")
    func backFromScanningAnExistingHostGoesToChoosingAService() {
        let parts = Self.makeParts()
        parts.setup.scanExistingHost()

        parts.setup.backFromScanning()

        #expect(parts.setup.step == .chooseService)
        #expect(parts.setup.setupCode == nil)
    }

    @Test("再次選別的中繼服務後掃描再返回:回到最後選的那個")
    func backFromScanningReturnsToTheLastChosenService() {
        let other = "fedcba9876543210fedcba9876543210"
        let parts = Self.makeParts(services: [
            RelayService(accountID: Self.accountID, relayURL: Self.relayURL, version: "2.0.0"),
            RelayService(accountID: other, relayURL: "wss://purrdr-relay.other.workers.dev", version: "2.0.0"),
        ])
        parts.setup.select(accountID: other)
        parts.setup.finishInstall()
        parts.setup.beginScanning()

        parts.setup.backFromScanning()

        #expect(parts.setup.step == .showCode)
        #expect(parts.setup.selectedAccountID == other)
        #expect(parts.setup.setupCode != nil)
    }

    // MARK: - 選中繼服務與設定碼

    @Test("一開始在選中繼服務:列出手機上的中繼服務,還沒有設定碼")
    func startsByChoosingAService() {
        let parts = Self.makeParts()

        #expect(parts.setup.step == .chooseService)
        #expect(parts.setup.services.map(\.accountID) == [Self.accountID])
        #expect(parts.setup.setupCode == nil)
    }

    @Test("沒有中繼服務:清單是空的(畫面引導貼 Cloudflare 權杖部署),不能產生設定碼")
    func noServicesYet() {
        let parts = Self.makeParts(services: [])

        #expect(parts.setup.services.isEmpty)
        parts.setup.select(accountID: Self.accountID)
        #expect(parts.setup.step == .chooseService)
        #expect(parts.setup.setupCode == nil)
    }

    @Test("選一個中繼服務:先到安裝步驟,還沒有設定碼(金鑰不因安裝耗時而停留)")
    func selectingShowsInstallBeforeAnyCode() {
        let parts = Self.makeParts()

        parts.setup.select(accountID: Self.accountID)

        #expect(parts.setup.step == .install)
        #expect(parts.setup.setupCode == nil)
    }

    @Test("安裝步驟按下一步(或略過):才產生設定碼(含該服務的網址)與房間 id,進到顯示設定碼")
    func continuingGeneratesTheCode() throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)

        parts.setup.finishInstall()

        #expect(parts.setup.step == .showCode)
        let setup = try #require(parts.setup.setupCode)
        #expect(setup.code.hasPrefix("purrdr-relay-v1:"))
        #expect(setup.roomID.count == 64)
        #expect(parts.setup.hostCommand == "purrdr relay set")
    }

    @Test("沒選中繼服務、還沒到安裝步驟:按下一步不產生設定碼")
    func finishingInstallNeedsAChosenService() {
        let parts = Self.makeParts()

        parts.setup.finishInstall()

        #expect(parts.setup.step == .chooseService)
        #expect(parts.setup.setupCode == nil)
    }

    @Test("安裝步驟按返回:回到選中繼服務")
    func backFromInstall() {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()

        parts.setup.backToServices()

        #expect(parts.setup.step == .chooseService)
    }

    @Test("中繼服務網址壞掉:不產生設定碼,說明要重新部署")
    func invalidServiceURL() {
        let parts = Self.makeParts(services: [RelayService(accountID: Self.accountID, relayURL: "ftp://nope", version: "2.0.0")])

        parts.setup.select(accountID: Self.accountID)

        #expect(parts.setup.step == .chooseService)
        #expect(parts.setup.setupCode == nil)
        #expect(parts.setup.problem == .invalidServiceURL)
    }

    @Test("回上一步:設定碼立刻丟掉(金鑰只在顯示設定碼時短暫持有);再選會產生新的")
    func backDiscardsTheCode() throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()
        let first = try #require(parts.setup.setupCode)

        parts.setup.backToServices()
        #expect(parts.setup.setupCode == nil)
        #expect(parts.setup.step == .chooseService)

        parts.setup.select(accountID: Self.accountID)

        parts.setup.finishInstall()
        #expect(try #require(parts.setup.setupCode) != first)
    }

    @Test("設定碼不出現在任何字串表示(日誌、診斷輸出)")
    func codeIsNeverPrinted() throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()
        let code = try #require(parts.setup.setupCode).code

        #expect(!"\(parts.setup)".contains(code))
        #expect(!String(reflecting: parts.setup).contains(code))
    }

    // MARK: - 掃 QR 配對

    @Test("開始掃 QR:設定碼丟掉、記住預期的房間 id;主機名稱用使用者填的")
    func beginScanningDropsTheCode() throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()
        parts.setup.hostName = "  書房主機  "

        parts.setup.beginScanning()

        #expect(parts.setup.setupCode == nil)
        #expect(parts.setup.step == .scanning)
    }

    @Test("掃到剛設定的主機的 QR:配對成功,存下主機(名稱、中繼服務網址、房間)、裝置權杖與 app 金鑰")
    func pairsTheHostJustConfigured() async throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()
        let roomID = try #require(parts.setup.setupCode).roomID
        parts.setup.hostName = "書房主機"
        parts.setup.beginScanning()
        parts.pairing.statuses = [
            .pending(verificationCode: "123456", expiresAt: "2099-01-01T00:00:00Z"),
            .approved(deviceToken: "purrdr_dt_abc", appKey: Self.appKey),
        ]

        #expect(parts.setup.pairing.scan(Self.invitationLink(roomID: roomID)))
        await parts.setup.pairing.settled()

        #expect(parts.setup.pairing.phase == .approved)
        let entry = try #require(parts.saved.hosts.first)
        #expect(entry.host.name == "書房主機")
        #expect(entry.token == "purrdr_dt_abc")
        #expect(entry.appKey == Self.appKey)
        guard case .relay(let address) = entry.host.connection else {
            Issue.record("存下的不是中繼主機")
            return
        }
        #expect(address.keyHash == roomID)
        #expect(address.relayURL == "https://purrdr-relay.mysub.workers.dev")
    }

    @Test("名稱留白:用預設名稱")
    func blankNameFallsBack() async throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()
        let roomID = try #require(parts.setup.setupCode).roomID
        parts.setup.hostName = "   "
        parts.setup.beginScanning()
        parts.pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]

        parts.setup.pairing.scan(Self.invitationLink(roomID: roomID))
        await parts.setup.pairing.settled()

        #expect(parts.saved.hosts.first?.host.name == "Host")
    }

    @Test("掃到別台主機的 QR(房間 id 不是剛產生的):不送配對請求,說明 QR 與主機不符")
    func otherHostsQRIsRejected() async throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()
        parts.setup.beginScanning()

        parts.setup.pairing.scan(Self.invitationLink(roomID: String(repeating: "11", count: 32)))
        await parts.setup.pairing.settled()

        #expect(parts.setup.pairing.phase == .problem(.wrongHost))
        #expect(parts.pairing.invitations.isEmpty)
        #expect(parts.saved.hosts.isEmpty)
    }

    @Test("沒有 Cloudflare 權杖也能配對:不需要權杖與會員,直接掃 QR(家人的手機)")
    func pairingNeedsNoTokenOrMember() async throws {
        let parts = Self.makeParts(services: [])
        parts.pairing.statuses = [.approved(deviceToken: "purrdr_dt_abc", appKey: Self.appKey)]

        parts.setup.scanExistingHost()
        parts.setup.pairing.scan(Self.invitationLink(roomID: String(repeating: "11", count: 32)))
        await parts.setup.pairing.settled()

        #expect(parts.setup.step == .scanning)
        #expect(parts.setup.pairing.phase == .approved)
        #expect(parts.saved.hosts.count == 1)
    }

    @Test("驗證碼錯誤、核准被拒、逾時:各有說明,不存任何東西")
    func pairingProblems() async throws {
        let cases: [(RelayPairingStatus, RelayPairingProblem)] = [
            (.failed(.invalidPairingCode, retryAfterMs: nil), .wrongCode),
            (.denied, .denied),
            (.expired, .expired),
        ]
        for (status, expected) in cases {
            let parts = Self.makeParts()
            parts.setup.select(accountID: Self.accountID)
            parts.setup.finishInstall()
            let roomID = try #require(parts.setup.setupCode).roomID
            parts.setup.beginScanning()
            parts.pairing.statuses = [status]

            parts.setup.pairing.scan(Self.invitationLink(roomID: roomID))
            await parts.setup.pairing.settled()

            #expect(parts.setup.pairing.phase == .problem(expected))
            #expect(parts.saved.hosts.isEmpty)
        }
    }

    @Test("離開引導:設定碼丟掉、配對中斷")
    func finishingDropsEverything() throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()

        parts.setup.finish()

        #expect(parts.setup.setupCode == nil)
    }

    @Test("核准完成:設定碼已丟掉,引導回到起點")
    func approvalClearsTheCode() async throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()
        let roomID = try #require(parts.setup.setupCode).roomID
        parts.setup.beginScanning()
        parts.pairing.statuses = [.approved(deviceToken: "t", appKey: Self.appKey)]

        parts.setup.pairing.scan(Self.invitationLink(roomID: roomID))
        await parts.setup.pairing.settled()

        #expect(parts.setup.setupCode == nil)
    }

    @Test("離開設定碼頁(系統返回、切分頁、關閉引導都走 finish):回安裝步驟,再進到設定碼頁一定有新的設定碼,掃描仍比對房間 id")
    func leavingTheCodePageNeverKeepsAPageWithoutItsCode() async throws {
        let parts = Self.makeParts()
        parts.setup.select(accountID: Self.accountID)
        parts.setup.finishInstall()
        let first = try #require(parts.setup.setupCode)

        parts.setup.finish()

        #expect(parts.setup.step == .install)
        #expect(parts.setup.setupCode == nil)
        // 不在設定碼頁時「我已設定好主機」沒有作用(否則會不比對房間就掃描)。
        parts.setup.beginScanning()
        #expect(parts.setup.step == .install)

        parts.setup.finishInstall()
        let second = try #require(parts.setup.setupCode)
        #expect(second != first)
        parts.setup.beginScanning()
        parts.setup.pairing.scan(Self.invitationLink(roomID: first.roomID))
        await parts.setup.pairing.settled()
        #expect(parts.setup.pairing.phase == .problem(.wrongHost), "舊房間的 QR 不配對")
        #expect(parts.pairing.invitations.isEmpty)
    }
}
