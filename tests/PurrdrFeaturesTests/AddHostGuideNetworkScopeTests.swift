import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Synchronization
import PurrdrHTTPS
import Testing

@MainActor
@Suite("新增主機引導:你會在哪裡用這台主機(#1629)")
struct AddHostGuideNetworkScopeTests {
    typealias Base = AddHostGuideHTTPSTests

    static func link(_ address: String, extra: String = "") -> String {
        "purrdr://pair?address=\(address.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)&code=K7QM-2XPA\(extra)"
    }

    static func atPair(system: HostOperatingSystem = .macOS) async throws -> Base.Rig {
        let rig = try await Base.rig()
        Base.atInstall(rig.model, system: system)
        rig.model.advance()
        return rig
    }

    @Test("掃到內部位址:先問在哪裡用,配對碼還沒送出;只在家裡一步就繼續")
    func scannedInternalAddressAsksFirst() async throws {
        let rig = try await Self.atPair()
        #expect(rig.model.applyScannedCode(Self.link("https://192.168.1.20:47821")))
        #expect(rig.model.step == .networkScope)
        #expect(rig.http.requests.isEmpty)
        #expect(rig.model.progress.position == 4)
        rig.model.stayOnSameNetwork()
        #expect(rig.model.step == .test)
        #expect(!rig.model.awaitsTestConfirmation)
        await rig.model.testConnection()
        #expect(rig.model.save() != nil)
    }

    @Test("Tailscale、對外 IP、網域與判斷不準的名稱:不多問", arguments: [
        "https://studio.tail1234.ts.net", "https://100.101.102.103", "https://203.0.113.5:47821", "https://home.example.com", "https://studio",
    ])
    func otherAddressesGoStraight(address: String) async throws {
        let rig = try await Self.atPair()
        #expect(rig.model.applyScannedCode(Self.link(address)))
        #expect(rig.model.step == .test)
    }

    @Test("手動輸入與從連結進來也一樣先問;返回回到上一步")
    func manualAndImported() async throws {
        let rig = try await Self.atPair()
        rig.model.pairAddress = "studio.local"
        rig.model.pairingCode = "K7QM-2XPA"
        rig.model.advance()
        #expect(rig.model.step == .networkScope)
        rig.model.back()
        #expect(rig.model.step == .pair)

        let imported = try await Base.rig(shortcut: .importLink(URL(string: Self.link("https://192.168.1.20:47821"))!))
        #expect(imported.model.pages == [.networkScope])
        #expect(imported.http.requests.isEmpty)
        imported.model.stayOnSameNetwork()
        #expect(imported.model.step == .test)
        imported.model.back()
        #expect(imported.model.step == .networkScope)
    }

    @Test("設定外部位址:輸入、可拷貝的指令、路由器要轉的埠,再掃新的 QR code 就到測試連線")
    func publicAddressPath() async throws {
        let rig = try await Self.atPair()
        rig.model.applyScannedCode(Self.link("https://192.168.1.20:47821"))
        rig.model.connectFromAnywhere()
        #expect(rig.model.step == .awayMethod)
        rig.model.usePublicAddress()
        #expect(rig.model.step == .publicAddress)
        #expect(!rig.model.canAdvance)
        #expect(rig.model.publicAddressProblem == nil)
        rig.model.publicAddress = "192.168.1.20"
        #expect(rig.model.publicAddressProblem == .sameNetwork)
        #expect(!rig.model.canAdvance)
        rig.model.publicAddress = "home.example.com:8443"
        #expect(rig.model.publicAddressProblem == nil)
        rig.model.advance()
        #expect(rig.model.step == .publicSetup)
        let steps = rig.model.publicSetupInstructions
        #expect(steps.compactMap(\.command) == ["purrdr https set home.example.com:8443 --listen-port 47821", "purrdr pair --wait"])
        #expect(steps.contains { $0.text.contains("8443") && $0.text.contains("47821") })
        #expect(rig.model.applyScannedCode(Self.link("https://home.example.com:8443")))
        #expect(rig.model.step == .test)
        #expect(rig.model.connectionTarget == "home.example.com:8443")
    }

    @Test("不掃描改手動輸入:位址與埠已填好,只差新的配對碼,步驟只剩顯示配對碼")
    func publicAddressTypedByHand() async throws {
        let rig = try await Self.atPair()
        rig.model.applyScannedCode(Self.link("https://192.168.1.20:47821"))
        rig.model.connectFromAnywhere()
        rig.model.usePublicAddress()
        rig.model.publicAddress = "203.0.113.5"
        rig.model.advance()
        rig.model.enterPublicPairing()
        #expect(rig.model.step == .pair)
        #expect(rig.model.pairAddress == "203.0.113.5")
        #expect(rig.model.pairPort == "47821")
        #expect(rig.model.pairingCode.isEmpty)
        #expect(rig.model.pairInstructions.compactMap(\.command) == ["purrdr pair --wait"])
        rig.model.pairingCode = "K7QM-2XPA"
        rig.model.advance()
        #expect(rig.model.step == .test)
    }

    @Test("主機監聽的埠:沿用掃到的;443 只有主機自己的憑證才沿用", arguments: [
        ("https://192.168.1.20:47821", "", 47821), ("https://192.168.1.20:9000", "", 9000), ("https://192.168.1.20", "", 47821),
        ("https://192.168.1.20", "&tf=TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY", 443),
    ])
    func listenPort(address: String, extra: String, port: Int) async throws {
        let rig = try await Self.atPair(system: .windows)
        rig.model.applyScannedCode(Self.link(address, extra: extra))
        rig.model.connectFromAnywhere()
        rig.model.usePublicAddress()
        rig.model.publicAddress = "203.0.113.5"
        #expect(rig.model.publicSetupInstructions.compactMap(\.command).first == "purrdr https set 203.0.113.5:\(port) --listen-port \(port)")
    }

    @Test("連線方式表單:HTTPS 與 SSH 填內部位址時提醒,其他不提醒,都不擋")
    func formReminder() async throws {
        let http = FakeHostServiceHTTP()
        let form = HostEditorModel(
            store: MemoryHostStore(), hostService: HostServiceConnections().access(tokens: InMemoryDeviceTokenStore(), http: http),
            makeChannel: ChannelFactory().make)
        form.connectionMethod = .https
        for (address, expected) in [("192.168.1.20", true), ("https://studio.local:47821", true), ("home.example.com", false), ("", false)] {
            form.address = address
            #expect(form.worksOnSameNetworkOnly == expected, "\(address)")
        }
        form.connectionMethod = .openSSH
        form.address = "10.0.0.5"
        #expect(form.worksOnSameNetworkOnly)
        form.connectionMethod = .tailscaleSSH
        #expect(!form.worksOnSameNetworkOnly)
    }

    static let pin = "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY"

    @Test("QR 帶的 TLS 指紋一路帶到存好的主機:掃描、問完在哪裡用、從連結進來都一樣", arguments: ["import"])
    func keepsTheTLSPin(entry: String) async throws {
        let link = Self.link("https://192.168.1.20:47821", extra: "&tf=\(Self.pin)")
        let rig: Base.Rig
        if entry == "scan" {
            rig = try await Self.atPair()
            #expect(rig.model.applyScannedCode(link))
        } else {
            rig = try await Base.rig(shortcut: .importLink(URL(string: link)!))
        }
        #expect(rig.model.step == .networkScope)
        rig.model.stayOnSameNetwork()
        await rig.model.testConnection()
        #expect(rig.http.pairPins == [TLSKeyFingerprint(base64URL: Self.pin)])
        #expect(rig.model.save()?.hostService?.tlsPin == TLSKeyFingerprint(base64URL: Self.pin))
    }

    @Test("待配對的主機:位址沒改就沿用原本釘住的 TLS 指紋,改了就不帶")
    func pendingPairingKeepsTheStoredPin() async throws {
        var address = HostServiceAddress("https://192.168.1.20:47821")!
        address.tlsPin = TLSKeyFingerprint(base64URL: Self.pin)
        let host = HostConfiguration(name: "Studio", connection: .https(address))
        let rig = try await Base.rig(shortcut: .needsPairing(host))
        #expect(rig.model.enteredHostServiceAddress?.tlsPin == address.tlsPin)
        rig.model.pairAddress = "203.0.113.5"
        #expect(rig.model.enteredHostServiceAddress?.tlsPin == nil)
    }


    @Test("UI 測試替身的慢核准由事件決定:PEND-0002 永遠不核准(取消才有得按),換新配對碼就核准")
    func slowApprovalApprovesOnTheSecondWait() async throws {
        let polls = Mutex(0)
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let access = HostServiceAccess.uiTesting(base: service.connection())
        let flow = HostConnectionFlow(
            store: MemoryHostStore(), hostService: access, makeChannel: ChannelFactory().make,
            sleep: { duration in
                guard duration == HostConnectionFlow.approvalPollInterval else { return try await suspendUntilCancelled() }
                // 輪詢很多次仍是待核准;上限之後丟出,測試不會掛住。
                if polls.withLock({ $0 += 1; return $0 }) > 40 { throw CancellationError() }
            })
        let draft = HostConnectionDraft(
            name: "Studio", connection: .https(HostServiceAddress("https://192.168.1.20:47821")!, pairingCode: "PEND-0002"))
        await flow.test(draft)
        guard case .awaitingApproval = flow.phase else { Issue.record("第一次等待就結束了:\(flow.phase)"); return }
        #expect(polls.withLock { $0 } == 41)
        flow.cancelTest()
        polls.withLock { $0 = 0 }
        await flow.test(HostConnectionDraft(
            name: "Studio", connection: .https(HostServiceAddress("https://192.168.1.20:47821")!, pairingCode: "PEND-0001")))
        guard case .connected = flow.phase else { Issue.record("換新配對碼沒有核准:\(flow.phase)"); return }
        #expect(polls.withLock { $0 } < 5)
    }

    @Test("配對頁預設用 Tailscale;換成自己的網域或 IP 看到它的步驟,換來換去填的內容都在")
    func choosingTheRoute() async throws {
        let model = try await Self.atPair().model
        #expect(model.pairingRoute == .tailscale)
        #expect(model.showsPairingRoute)
        #expect(model.pairInstructions.compactMap(\.command) == ["purrdr tailscale set", "purrdr pair --wait"])
        model.pairingRoute = .ownAddress
        #expect(model.pairInstructions.isEmpty)
        #expect(model.ownAddressProblem == nil)
        model.ownAddress = "192.168.1.20"
        #expect(model.pairInstructions.compactMap(\.command) == ["purrdr https set 192.168.1.20:47821 --listen-port 47821", "purrdr pair --wait"])
        model.ownAddress = "home.example.com"
        #expect(model.pairInstructions.compactMap(\.command) == ["purrdr https set home.example.com:47821 --listen-port 47821", "purrdr pair --wait"])
        model.ownAddress = "192.168.1.20"
        #expect(model.hasProgress)
        model.pairingRoute = .tailscale
        model.pairingRoute = .ownAddress
        #expect(model.ownAddress == "192.168.1.20")
        model.ownAddress = "studio.tail1234.ts.net"
        #expect(model.ownAddressProblem == .tailscale)
    }

    @Test("已經填了家裡的位址就不再問在哪裡用;沒回答過(用 Tailscale、還沒填、填對外位址)才問", arguments: [
        (HostPairingRoute.ownAddress, "192.168.1.20", AddHostGuideModel.Step.test),
        (.ownAddress, "studio-mac", .test),
        (.ownAddress, "", .networkScope),
        (.ownAddress, "home.example.com", .networkScope),
        (.tailscale, "192.168.1.20", .networkScope),
    ])
    func doesNotAskTwice(route: HostPairingRoute, typed: String, step: AddHostGuideModel.Step) async throws {
        let model = try await Self.atPair().model
        model.pairingRoute = route
        model.ownAddress = typed
        #expect(model.applyScannedCode(Self.link("https://192.168.1.20:47821")))
        #expect(model.step == step)
    }

    @Test("填過的對外位址帶到外部位址那一頁;走完那條路回手動輸入時不再問用哪一種")
    func publicAnswerCarriesOver() async throws {
        let model = try await Self.atPair().model
        model.pairingRoute = .ownAddress
        model.ownAddress = "home.example.com"
        model.applyScannedCode(Self.link("https://192.168.1.20:47821"))
        model.connectFromAnywhere()
        model.usePublicAddress()
        #expect(model.publicAddress == "home.example.com")
        model.advance()
        model.enterPublicPairing()
        #expect(model.step == .pair)
        #expect(!model.showsPairingRoute)
        #expect(model.pairInstructions.compactMap(\.command) == ["purrdr pair --wait"])
    }

    @Test("手動欄跟著上面填的位址與埠走;使用者在手動欄改過的那一欄不被蓋掉")
    func manualFieldsFollowOwnAddress() async throws {
        let model = try await Self.atPair().model
        model.pairingRoute = .ownAddress
        model.ownAddress = "192.168.1.20"
        #expect(model.pairAddress == "192.168.1.20")
        #expect(model.pairPort == "47821")
        model.ownAddress = "10.0.0.2:9000"
        #expect(model.pairAddress == "10.0.0.2")
        #expect(model.pairPort == "9000")
        // 欄位原樣寫回(聚焦、收鍵盤)不算改過。
        model.pairAddress = "10.0.0.2"
        model.pairPort = "9000"
        model.ownAddress = "10.0.0.3"
        #expect(model.pairAddress == "10.0.0.3")
        model.pairPort = "9001"
        model.ownAddress = "10.0.0.4:9002"
        #expect(model.pairAddress == "10.0.0.4")
        #expect(model.pairPort == "9001")
        model.pairAddress = "10.0.0.9"
        model.ownAddress = "10.0.0.5"
        #expect(model.pairAddress == "10.0.0.9")
        model.pairingRoute = .tailscale
        #expect(model.pairAddress == "10.0.0.9")
    }

    @Test("不再問在哪裡用時,手動配對仍要先確認 TLS 指紋,確認前不送配對碼")
    func stillConfirmsTheFingerprint() async throws {
        let http = PresentingHTTP(.untrusted(HostConnectionFlowTLSConfirmTests.presented))
        let access = HostServiceAccess.ungated(pairing: HostServicePairing(http: http), deviceName: "iPhone")
        let model = AddHostGuideModel(store: MemoryHostStore(), hostService: access, makeChannel: ChannelFactory().make)
        Base.atInstall(model)
        model.advance()
        model.pairingRoute = .ownAddress
        model.ownAddress = "192.168.1.20"
        model.pairingCode = "K7QM-2XPA"
        model.advance()
        #expect(model.step == .test)
        await model.testConnection()
        #expect(model.phase == .confirmTLSFingerprint(HostConnectionFlowTLSConfirmTests.presented))
        #expect(http.pairPins.isEmpty)
        #expect(model.save() == nil)
    }

    @Test("位址已經知道(待配對或掃到)就不問用哪一種,步驟依位址種類;改掉位址才再問", arguments: [
        ("https://studio.tail1234.ts.net", ["purrdr tailscale set", "purrdr pair --wait"]),
        ("https://192.168.1.20:47821", ["purrdr pair --wait"]),
        ("https://home.example.com", ["purrdr pair --wait"]),
    ])
    func knownAddressDoesNotAsk(address: String, commands: [String]) async throws {
        let host = HostConfiguration(name: "Studio", connection: .https(HostServiceAddress(address)!))
        let model = try await Base.rig(shortcut: .needsPairing(host)).model
        #expect(!model.showsPairingRoute)
        #expect(model.pairInstructions.compactMap(\.command) == commands)
        model.pairAddress = ""
        #expect(model.showsPairingRoute)
    }

    @Test("連線方式表單:位址空著才問;選了自己的網域或 IP,Port 預設跟著換,填了就依位址種類")
    func formRoute() async throws {
        let form = HostEditorModel(store: MemoryHostStore(), hostService: .ungated(), makeChannel: ChannelFactory().make)
        form.connectionMethod = .https
        #expect(form.showsPairingRoute)
        #expect(form.pairingInstructions.compactMap(\.command) == ["purrdr tailscale set", "purrdr pair --wait"])
        form.pairingRoute = .ownAddress
        #expect(form.port == "47821")
        #expect(form.pairingInstructions.isEmpty)
        form.address = "203.0.113.5"
        #expect(!form.showsPairingRoute)
        #expect(form.pairingInstructions.compactMap(\.command) == ["purrdr https set 203.0.113.5:47821 --listen-port 47821", "purrdr pair --wait"])
        form.address = ""
        form.pairingRoute = .tailscale
        #expect(form.port == "443")
        form.port = "9000"
        form.pairingRoute = .ownAddress
        #expect(form.port == "9000")
    }


    @Test("連線方式表單:直接手填的尾點與中文網域,指令、URL 與儲存用同一個寫法")
    func formNormalizesTypedName() {
        let form = HostEditorModel(store: MemoryHostStore(), hostService: .ungated(), makeChannel: ChannelFactory().make)
        form.connectionMethod = .https
        form.address = "家.Example.com."
        form.port = "8443"
        #expect(form.enteredHostServiceAddress?.url.absoluteString == "https://xn--fct.example.com:8443")
        #expect(form.enteredHostServiceAddress?.hostName == "xn--fct.example.com")
        #expect(form.pairingInstructions.compactMap(\.command).first == "purrdr https set xn--fct.example.com:8443 --listen-port 47821")
    }


    @Test("指令跟著實際要配對的位址:手動欄改過或直接在手動欄打")
    func commandsFollowManualFields() async throws {
        let model = try await Self.atPair().model
        model.pairAddress = "192.168.1.20"
        #expect(model.pairInstructions.compactMap(\.command) == ["purrdr https set 192.168.1.20:47821 --listen-port 47821", "purrdr pair --wait"])
        let own = try await Self.atPair().model
        own.pairingRoute = .ownAddress
        own.ownAddress = "192.168.1.20"
        own.pairPort = "9001"
        #expect(own.pairInstructions.compactMap(\.command) == ["purrdr https set 192.168.1.20:9001 --listen-port 9001", "purrdr pair --wait"])
    }

}
