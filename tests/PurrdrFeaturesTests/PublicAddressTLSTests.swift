import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

@testable import PurrdrFeatures

@MainActor
@Suite("設定外部位址後確認 TLS 指紋")
struct PublicAddressTLSTests {
    typealias Form = HTTPSConnectionAdditionTests
    typealias Scope = AddHostGuideNetworkScopeTests

    static let hostKey = TLSKeyFingerprint(base64URL: "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY")!
    static let otherKey = TLSKeyFingerprint(digest: Data(repeating: 7, count: 32))!

    let host = Form().host

    func form(statuses: [String] = [Form.approved]) async throws -> (Form.Rig, ConnectionAddition, HostEditorModel) {
        let rig = try await Form.Rig(host: host, statuses: statuses)
        rig.http.presentation = .untrusted(Self.hostKey)
        rig.http.hostKey = Self.hostKey
        let addition = try #require(rig.model.connectionAdditions.begin(.https, on: host))
        let form = try #require(addition.httpsForm)
        form.address = "203.0.113.5"
        form.port = "47821"
        form.pairingCode = "K7QM-2XPA"
        return (rig, addition, form)
    }

    @Test("表單:指紋確認在同一個獨立頁,確認前不送配對碼;取消回到表單、欄位都在,再試會重新詢問")
    func formConfirmsOnTheTestPage() async throws {
        let (rig, addition, form) = try await form()
        await form.test()
        #expect(form.phase == .confirmTLSFingerprint(Self.hostKey))
        #expect(form.showsTestPage)
        #expect(rig.http.pairPins.isEmpty)
        #expect(addition.phase == .settingUp)

        form.leaveTestPage()
        #expect(form.phase == .editing)
        #expect(!form.showsTestPage)
        #expect(form.address == "203.0.113.5")
        #expect(form.port == "47821")
        #expect(form.pairingCode == "K7QM-2XPA")
        #expect(rig.http.pairPins.isEmpty)

        await form.test()
        #expect(form.phase == .confirmTLSFingerprint(Self.hostKey))
        #expect(form.showsTestPage)
    }

    @Test("表單:確認指紋後接著等核准,核准後離開這一頁,存下的連線帶著指紋")
    func formContinuesToApproval() async throws {
        let (rig, addition, form) = try await form()
        await form.test()
        let testing = Task { await form.trustPresentedTLSFingerprint() }
        try await pollWhile(interval: .milliseconds(5)) { !form.phase.isAwaitingApproval }
        #expect(form.showsTestPage)
        await rig.gate.open()
        await testing.value
        guard case .connected = form.phase else { Issue.record("沒有連上:\(form.phase)"); return }
        #expect(!form.showsTestPage)
        #expect(rig.http.pairPins == [Self.hostKey])
        let saved = try #require(addition.save())
        #expect(saved.connections.last?.connection.hostService?.tlsPin == Self.hostKey)
    }

    @Test("表單:停在指紋確認時收起新增畫面,再打開還在同一頁")
    func closingTheSheetKeepsTheConfirmation() async throws {
        let (_, addition, form) = try await form()
        await form.test()
        form.testPageClosed()
        form.formClosed()
        #expect(form.phase == .confirmTLSFingerprint(Self.hostKey))
        #expect(form.showsTestPage)
        #expect(!addition.phase.isEnded)
    }

    @Test("QR code 的指紋對不上:這組碼不能再試,要換新的")
    func mismatchedScanNeedsANewCode() async throws {
        let (rig, _, form) = try await form()
        rig.http.hostKey = Self.otherKey
        #expect(form.applyScannedCode(Scope.link("https://203.0.113.5:47821", extra: "&tf=\(Self.hostKey.base64URL)")))
        await form.scannerClosed()
        guard case .failed = form.phase else { Issue.record("沒有失敗:\(form.phase)"); return }
        #expect(form.showsTestPage)
        #expect(form.failureNeedsNewCode)
    }

    @Test("確認過的指紋在存檔前變了:先擋下,再試時重新詢問新的指紋")
    func changedKeyAsksAgain() async throws {
        let (rig, _, form) = try await form()
        await form.test()
        rig.http.hostKey = Self.otherKey
        rig.http.presentation = .untrusted(Self.otherKey)
        await form.trustPresentedTLSFingerprint()
        guard case .failed = form.phase else { Issue.record("沒有擋下:\(form.phase)"); return }
        #expect(form.failureNeedsNewCode)
        form.leaveTestPage()
        await form.test()
        #expect(form.phase == .confirmTLSFingerprint(Self.otherKey))
    }

    func guideAtPublicSetup() async throws -> AddHostGuideHTTPSTests.Rig {
        let rig = try await Scope.atPair()
        rig.http.presentation = .untrusted(Self.hostKey)
        rig.http.hostKey = Self.hostKey
        rig.model.applyScannedCode(Scope.link("https://192.168.1.20:47821", extra: "&tf=\(Self.hostKey.base64URL)"))
        rig.model.connectFromAnywhere()
        rig.model.usePublicAddress()
        rig.model.publicAddress = "203.0.113.5:8443"
        rig.model.advance()
        return rig
    }

    @Test("引導:手動輸入外部位址要確認指紋;取消回到配對頁、欄位都在,確認後完成並存下指紋")
    func guideTypedByHand() async throws {
        let rig = try await guideAtPublicSetup()
        let model = rig.model
        model.enterPublicPairing()
        model.pairingCode = "K7QM-2XPA"
        model.advance()
        await model.testConnection()
        #expect(model.phase == .confirmTLSFingerprint(Self.hostKey))
        #expect(rig.http.requests.isEmpty)

        model.declineTLSFingerprint()
        model.back()
        #expect(model.step == .pair)
        #expect(model.pairAddress == "203.0.113.5")
        #expect(model.pairPort == "8443")
        #expect(model.pairingCode == "K7QM-2XPA")

        model.advance()
        await model.testConnection()
        await model.trustTLSFingerprint()
        let saved = try #require(model.save())
        #expect(saved.hostService?.tlsPin == Self.hostKey)
        #expect(rig.http.pairPins == [Self.hostKey])
    }

    @Test("引導:重新掃到帶指紋的 QR code 直接配對;沒帶指紋才確認,取消回到主機步驟")
    func guideScannedAgain() async throws {
        let pinned = try await guideAtPublicSetup()
        #expect(pinned.model.applyScannedCode(Scope.link("https://203.0.113.5:8443", extra: "&tf=\(Self.hostKey.base64URL)")))
        await pinned.model.testConnection()
        #expect(try #require(pinned.model.save()).hostService?.tlsPin == Self.hostKey)

        let rig = try await guideAtPublicSetup()
        #expect(rig.model.applyScannedCode(Scope.link("https://203.0.113.5:8443")))
        await rig.model.testConnection()
        #expect(rig.model.phase == .confirmTLSFingerprint(Self.hostKey))
        rig.model.declineTLSFingerprint()
        rig.model.back()
        #expect(rig.model.step == .publicSetup)
        #expect(rig.model.publicSetupInstructions.compactMap(\.command).first == "purrdr https set 203.0.113.5:8443 --listen-port 47821")
    }

    @Test("引導:從外部位址一路退回「在哪裡用」,位址與配對碼還是原本掃到的,可以改選只在家裡", arguments: [true, false])
    func goingBackRestoresTheHomeAddress(scans: Bool) async throws {
        let rig = try await guideAtPublicSetup()
        let model = rig.model
        if scans {
            #expect(model.applyScannedCode(Scope.link("https://203.0.113.5:8443")))
        } else {
            model.enterPublicPairing()
            model.pairingCode = "PEND-0001"
            model.advance()
            model.back()
        }
        model.back()
        #expect(model.step == .publicSetup)
        #expect(model.publicSetupInstructions.compactMap(\.command).first == "purrdr https set 203.0.113.5:8443 --listen-port 47821")
        while model.step != .networkScope, model.canGoBack { model.back() }
        #expect(model.pairAddress == "192.168.1.20")
        model.stayOnSameNetwork()
        await model.testConnection()
        #expect(try #require(model.save()).hostService?.url.absoluteString == "https://192.168.1.20:47821")
        #expect(rig.http.pairPins == [Self.hostKey])
    }

    func emptyForm() -> HostEditorModel {
        let form = HostEditorModel(
            store: MemoryHostStore(), hostService: HostServiceConnections().access(tokens: InMemoryDeviceTokenStore(), http: FakeHostServiceHTTP()),
            makeChannel: ChannelFactory().make)
        form.connectionMethod = .https
        return form
    }

    @Test("表單的主機步驟依位址種類:內部與外部都先設定位址,外部另要路由器,Tailscale 與還沒填才有 Tailscale 步驟", arguments: [
        ("192.168.1.20", "47821", ["purrdr https set 192.168.1.20:47821 --listen-port 47821", "purrdr pair --wait"]),
        ("studio.local", "443", ["purrdr https set studio.local:443 --listen-port 443", "purrdr pair --wait"]),
        ("203.0.113.5", "8443", ["purrdr https set 203.0.113.5:8443 --listen-port 47821", "purrdr pair --wait"]),
        ("home.example.com", "443", ["purrdr https set home.example.com:443 --listen-port 47821", "purrdr pair --wait"]),
        ("studio.tail1234.ts.net", "443", ["purrdr tailscale set", "purrdr pair --wait"]),
        ("", "443", ["purrdr tailscale set", "purrdr pair --wait"]),
    ])
    func formSteps(address: String, port: String, commands: [String]) {
        let form = emptyForm()
        form.address = address
        form.port = port
        #expect(form.pairingInstructions.compactMap(\.command) == commands)
    }

    @Test("表單:掃到的外部位址主機已經設定好,只留顯示 QR code;從內部位址改填外部位址時沿用主機監聽的埠")
    func formStepsAfterScanning() {
        let form = emptyForm()
        #expect(form.applyScannedCode(Scope.link("https://203.0.113.5:8443")))
        #expect(form.pairingInstructions.compactMap(\.command) == ["purrdr pair --wait"])
        #expect(form.applyScannedCode(Scope.link("https://192.168.1.20:9000")))
        #expect(form.pairingInstructions.compactMap(\.command) == ["purrdr pair --wait"])
        form.address = "203.0.113.5"
        #expect(form.pairingInstructions.compactMap(\.command).first == "purrdr https set 203.0.113.5:9000 --listen-port 9000")
    }
}
