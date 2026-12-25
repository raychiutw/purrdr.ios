import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導的 HTTPS 路徑與兩種捷徑(#344):匯入(配對 QR code)直接到測試連線,
/// 同步來、這支裝置還沒配對的主機直接到配對。只驗外部行為——下一步、顯示的指令、完成時存了什麼。
@MainActor
@Suite("新增主機引導：HTTPS")
struct AddHostGuideHTTPSTests {
    static let address = HostServiceAddress("studio.tail1234.ts.net")!
    static let pairingURL = URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net&code=K7QM-2XPA")!

    struct Rig {
        var store = MemoryHostStore()
        var tokens = InMemoryDeviceTokenStore()
        var http = FakeHostServiceHTTP()
        var connections = HostServiceConnections()
        var model: AddHostGuideModel
    }

    static func rig(
        store: MemoryHostStore = MemoryHostStore(), tokens: InMemoryDeviceTokenStore = InMemoryDeviceTokenStore(),
        shortcut: AddHostGuideModel.Shortcut? = nil
    ) async throws -> Rig {
        let http = FakeHostServiceHTTP()
        let connections = HostServiceConnections()
        connections.connections = [await HostServiceConnections.healthy()]
        let access = connections.access(tokens: tokens, http: http)
        let model: AddHostGuideModel
        if let shortcut {
            model = try AddHostGuideModel(store: store, hostService: access, makeChannel: ChannelFactory().make, shortcut: shortcut)
        } else {
            model = AddHostGuideModel(store: store, hostService: access, makeChannel: ChannelFactory().make)
        }
        return Rig(store: store, tokens: tokens, http: http, connections: connections, model: model)
    }

    static func atInstall(_ model: AddHostGuideModel, system: HostOperatingSystem = .macOS) {
        model.choose(system)
        model.choose(.https)
    }

    @Test("選 HTTPS:先選系統與連線方式、直接裝主機服務(沒有準備 Tailscale 那一步)、配對")
    func httpsStepsInOrder() async throws {
        let model = try await Self.rig().model
        model.choose(.macOS)
        model.choose(.https)
        #expect(model.step == .install)
        #expect(model.canAdvance)
        model.advance()
        #expect(model.step == .pair)
        #expect(model.pages == [.system, .kind, .install, .pair])
        #expect(model.pairInstructions.compactMap(\.command) == ["purrdr tailscale set", "purrdr pair --wait"])
        #expect(model.progress.total == 5)
        #expect(model.progress.position == 4)
    }

    @Test("等核准時按返回:那次申請只請主機作廢一次,不重新配對")
    func goingBackWhileWaitingRevokesOnce() async throws {
        let http = ApprovalHTTP(pairApproval: HostConnectionFlowApprovalTests.pending, statuses: [HostConnectionFlowApprovalTests.pending])
        let access = HostServiceAccess.ungated(
            tokens: InMemoryDeviceTokenStore(), pairing: HostServicePairing.untimed(http: http), deviceName: "iPhone") { _, _ in FakeHostConnection() }
        let model = AddHostGuideModel(store: MemoryHostStore(), hostService: access, makeChannel: ChannelFactory().make)
        Self.atInstall(model)
        model.advance()
        model.pairAddress = "studio.tail1234.ts.net"
        model.pairingCode = "K7QM-2XPA"
        model.advance()
        let testing = Task { await model.testConnection() }
        try await pollWhile(interval: .milliseconds(5)) { !model.phase.isAwaitingApproval }

        model.back()
        testing.cancel()
        await testing.value

        try await pollWhile { http.revokeCount < 1 }
        #expect(http.revokedTokens == ["token-new"])
        #expect(http.pairCount == 1)
    }

    @Test("配對頁:purrdr pair 找不到時，說明開新的終端機視窗或用安裝時印出的完整路徑")
    func pairInstructionsExplainCommandNotFound() async throws {
        let model = try await Self.rig().model
        Self.atInstall(model)
        model.advance()
        let notFound = model.pairInstructions.map(\.text).filter { $0.contains("purrdr pair isn’t") }
        #expect(notFound.contains { $0.contains("new terminal window") && $0.contains("full path") })
    }

    @Test("安裝頁改了主機系統:之後的配對步驟跟著換")
    func correctingTheSystem() async throws {
        let model = try await Self.rig().model
        Self.atInstall(model)
        model.correctSystem(.windows)
        #expect(model.step == .install)
        #expect(model.system == .windows)
        #expect(model.pairInstructions == HostServiceInstallGuide.pairingSteps(for: .windows))
    }

    @Test("掃到配對 QR code:帶入位址與配對碼，直接測試連線;不是配對連結就不動")
    func scanningPairingCode() async throws {
        let model = try await Self.rig().model
        Self.atInstall(model)
        model.advance()
        #expect(!model.applyScannedCode("https://example.com"))
        #expect(model.step == .pair)
        #expect(model.applyScannedCode(Self.pairingURL.absoluteString))
        #expect(model.step == .test)
        #expect(model.pairAddress == "studio.tail1234.ts.net")
        #expect(model.pairingCode == "K7QM-2XPA")
    }

    @Test("手動輸入位址、Port 與配對碼:缺一個不能往下;Port 預設 443")
    func manualPairing() async throws {
        let model = try await Self.rig().model
        Self.atInstall(model)
        model.advance()
        #expect(model.pairPort == "443")
        #expect(!model.canAdvance)
        model.pairAddress = "studio.tail1234.ts.net"
        #expect(!model.canAdvance)
        model.pairingCode = "k7qm-2xpa"
        #expect(model.canAdvance)
        model.pairPort = "x"
        #expect(!model.canAdvance)
        model.pairPort = "8443"
        model.advance()
        #expect(model.step == .test)
    }

    @Test("走完 HTTPS:配對、測試、儲存;權杖存在這支裝置，主機設定記 HTTPS 與位址，名稱取主機名稱第一段")
    func httpsPathSavesHost() async throws {
        let rig = try await Self.rig()
        Self.atInstall(rig.model)
        rig.model.advance()
        rig.model.pairAddress = "studio.tail1234.ts.net"
        rig.model.pairingCode = "k7qm-2xpa"
        rig.model.advance()
        await rig.model.testConnection()
        guard case .connected = rig.model.phase else { Issue.record("沒有連上:\(rig.model.phase)"); return }
        #expect(rig.store.hosts.isEmpty)
        let saved = try #require(rig.model.save())
        #expect(rig.model.step == .finished)
        #expect(saved.hostService == Self.address)
        #expect(saved.name == "studio")
        #expect(rig.store.hosts == [saved])
        #expect(try rig.tokens.deviceToken(for: saved.id) == "token-paired")
        #expect(rig.http.requests.first?.body?["pairing_code"] == "K7QM-2XPA")
    }

    @Test("配對碼不對:說明原因、不能儲存;返回改配對碼")
    func wrongCodeFails() async throws {
        let rig = try await Self.rig()
        Self.atInstall(rig.model)
        rig.model.advance()
        rig.model.pairAddress = "studio.tail1234.ts.net"
        rig.model.pairingCode = "ZZZZ-ZZZZ"
        rig.model.advance()
        await rig.model.testConnection()
        #expect(rig.model.phase == .failed(DisplayedError(error: HostServiceError.pairingCodeInvalid, connection: .https)))
        #expect(rig.model.save() == nil)
        rig.model.back()
        #expect(rig.model.step == .pair)
    }

    @Test("取消時，配對換得但沒存的權杖請主機撤銷")
    func cancelRevokesUnsavedPairing() async throws {
        let rig = try await Self.rig(shortcut: .importLink(Self.pairingURL))
        await rig.model.testConnection()
        rig.model.cancel()
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.http.requests.contains { $0.url.path() == "/v1/revoke" })
        #expect(rig.store.hosts.isEmpty)
    }

    @Test("配對碼不能用了:回到配對頁換新的碼,從一步步走來或從連結進來都一樣(#1632)")
    func newCodeReturnsToPairing() async throws {
        let walked = try await Self.rig()
        Self.atInstall(walked.model)
        walked.model.advance()
        walked.model.pairAddress = "studio.tail1234.ts.net"
        walked.model.pairingCode = "ZZZZ-ZZZZ"
        walked.model.advance()
        await walked.model.testConnection()
        #expect(walked.model.failureNeedsNewCode)
        walked.model.returnToPairing()
        #expect(walked.model.step == .pair)
        #expect(walked.model.phase == .editing)
        #expect(walked.model.pages.last == .pair && walked.model.pages.first == .system)

        let imported = try await Self.rig(
            shortcut: .importLink(URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.tail1234.ts.net&code=ZZZZ-ZZZZ")!))
        await imported.model.testConnection()
        #expect(imported.model.failureNeedsNewCode)
        imported.model.returnToPairing()
        #expect(imported.model.pages == [.pair])
        #expect(imported.model.applyScannedCode(Self.pairingURL.absoluteString))
    }

    @Test("從連結進來的測試頁按取消:停止並回到確認那一刻,不是按了沒反應(#1630)")
    func cancelFromImportedLinkReturnsToConfirmation() async throws {
        let rig = try await Self.rig(shortcut: .importLink(Self.pairingURL))
        await rig.model.testConnection()
        rig.model.back()
        #expect(rig.model.phase == .editing)
        #expect(rig.model.awaitsTestConfirmation)
    }

    // MARK: - 捷徑

    @Test("匯入配對 QR code 連結:直接到測試連線，測試通過後儲存")
    func pairingLinkGoesToTest() async throws {
        let rig = try await Self.rig(shortcut: .importLink(Self.pairingURL))
        #expect(rig.model.step == .test)
        #expect(rig.model.kind == .https)
        await rig.model.testConnection()
        let saved = try #require(rig.model.save())
        #expect(saved.hostService == Self.address)
        #expect(try rig.tokens.deviceToken(for: saved.id) == "token-paired")
    }

    @Test("匯入配對連結只到確認頁:顯示完整位址、不送任何請求，按下測試才送(#573)")
    func importedLinkWaitsForConfirmationBeforeAnyRequest() async throws {
        let rig = try await Self.rig(shortcut: .importLink(Self.pairingURL))

        #expect(rig.model.step == .test)
        #expect(rig.model.awaitsTestConfirmation)
        #expect(rig.model.connectionTarget == "\(Self.address.hostName):\(Self.address.port)")
        #expect(rig.http.requests.isEmpty)

        await rig.model.testConnection()

        #expect(!rig.model.awaitsTestConfirmation)
        #expect(!rig.http.requests.isEmpty)
    }

    @Test("自己一步步走到測試頁不需要再確認一次")
    func manualWalkDoesNotAwaitConfirmation() async throws {
        let model = try await Self.rig().model
        #expect(!model.awaitsTestConfirmation)
    }

    @Test("新增主機時的配對與撤銷也計入數據用量:記在即將儲存的那台主機底下(#353)")
    func pairingAndRevokeAreMetered() async throws {
        let rig = try await Self.rig(shortcut: .importLink(Self.pairingURL))
        let meter = TrafficMeter(store: InMemoryTrafficStore())
        rig.model.attachTraffic { meter.recorder(for: $0.uuidString) }

        await rig.model.testConnection()
        let saved = try #require(rig.model.save())

        let usage = try #require(meter.today()[saved.id.uuidString]?[.other])
        #expect(usage.sent > 0 && usage.received > 0, "配對請求送出的與收到的位元組")
    }

    @Test("壞連結:引導接不了，丟錯")
    func unsupportedLinksThrow() async throws {
        #expect(throws: (any Error).self) {
            try AddHostGuideModel(
                store: MemoryHostStore(), makeChannel: ChannelFactory().make,
                shortcut: .importLink(URL(string: "https://example.com")!))
        }
    }

    @Test("同步來、這支裝置還沒配對的主機:直接到配對，位址已帶入;配對後存回同一台主機(id 與名稱不變)")
    func unpairedHostGoesToPair() async throws {
        let existing = HostConfiguration(name: "Synced Studio", hostService: Self.address)
        let store = MemoryHostStore()
        store.hosts = [existing]
        let rig = try await Self.rig(store: store, shortcut: .needsPairing(existing))
        #expect(rig.model.step == .pair)
        #expect(rig.model.pairAddress == "studio.tail1234.ts.net")
        #expect(!rig.model.canGoBack)
        rig.model.pairingCode = "K7QM-2XPA"
        rig.model.advance()
        await rig.model.testConnection()
        let saved = try #require(rig.model.save())
        #expect(saved.id == existing.id)
        #expect(saved.name == "Synced Studio")
        #expect(store.hosts == [saved])
        #expect(try rig.tokens.deviceToken(for: existing.id) == "token-paired")
    }

    @Test("需要配對的捷徑只收 HTTPS 主機")
    func needsPairingRequiresHTTPSHost() async throws {
        let ssh = HostConfiguration(name: "SSH", endpoint: SSHEndpoint(host: "studio-mac", username: "ray"))
        #expect(throws: AddHostGuideModel.ShortcutError.needsEditor) {
            try AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make, shortcut: .needsPairing(ssh))
        }
    }
}
