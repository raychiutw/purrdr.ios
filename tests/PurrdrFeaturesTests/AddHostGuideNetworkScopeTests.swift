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
        #expect(steps.compactMap(\.command) == ["purrdr https set home.example.com:8443 --listen-port 47821", "purrdr pair"])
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
        #expect(rig.model.pairInstructions.compactMap(\.command) == ["purrdr pair"])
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

    @Test("QR 帶的 TLS 指紋一路帶到存好的主機:掃描、問完在哪裡用、從連結進來都一樣", arguments: ["scan", "import"])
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
        #expect(rig.http.pins == [TLSKeyFingerprint(base64URL: Self.pin)])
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


    @Test("UI 測試替身的慢核准由事件決定:第一次等待不核准(取消才有得按),取消後重新等待就核准")
    func slowApprovalApprovesOnTheSecondWait() async throws {
        let polls = Mutex(0)
        let service = await InMemoryHostService.serving(recordedSnapshots: [Fixtures.data("session.snapshot.ndjson")])
        let access = HostServiceAccess.uiTesting(base: service.connection())
        let flow = HostConnectionFlow(
            store: MemoryHostStore(), hostService: access, makeChannel: ChannelFactory().make,
            sleep: { duration in
                guard duration == HostConnectionFlow.approvalPollInterval else { return try await suspendUntilCancelled() }
                // 第一次等待輪詢很多次仍是待核准;上限之後丟出,測試不會掛住。
                if polls.withLock({ $0 += 1; return $0 }) > 40 { throw CancellationError() }
            })
        let draft = HostConnectionDraft(
            name: "Studio", connection: .https(HostServiceAddress("https://192.168.1.20:47821")!, pairingCode: "PEND-0002"))
        await flow.test(draft)
        guard case .awaitingApproval = flow.phase else { Issue.record("第一次等待就結束了:\(flow.phase)"); return }
        #expect(polls.withLock { $0 } == 41)
        flow.cancelTest()
        polls.withLock { $0 = 0 }
        await flow.test(draft)
        guard case .connected = flow.phase else { Issue.record("第二次沒有核准:\(flow.phase)"); return }
        #expect(polls.withLock { $0 } < 5)
    }

    @Test("配對頁預設用 Tailscale;換成自己的網域或 IP 看到它的步驟,換來換去填的內容都在")
    func choosingTheRoute() async throws {
        let model = try await Self.atPair().model
        #expect(model.pairingRoute == .tailscale)
        #expect(model.showsPairingRoute)
        #expect(model.pairInstructions.compactMap(\.command) == ["purrdr tailscale set", "purrdr pair"])
        model.pairingRoute = .ownAddress
        #expect(model.pairInstructions.isEmpty)
        #expect(model.ownAddressProblem == nil)
        model.ownAddress = "192.168.1.20"
        #expect(model.pairInstructions.compactMap(\.command) == ["purrdr https set 192.168.1.20:47821 --listen-port 47821", "purrdr pair"])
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
        #expect(model.pairInstructions.compactMap(\.command) == ["purrdr pair"])
    }

    @Test("手動輸入時帶入已經填過的位址與埠;自己填過手動欄位的不覆蓋")
    func prefillsManualPairing() async throws {
        let model = try await Self.atPair().model
        model.pairingRoute = .ownAddress
        model.ownAddress = "192.168.1.20"
        model.prefillManualPairing()
        #expect(model.pairAddress == "192.168.1.20")
        #expect(model.pairPort == "47821")
        model.pairAddress = "10.0.0.2"
        model.prefillManualPairing()
        #expect(model.pairAddress == "10.0.0.2")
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
        model.prefillManualPairing()
        model.pairingCode = "K7QM-2XPA"
        model.advance()
        #expect(model.step == .test)
        await model.testConnection()
        #expect(model.phase == .confirmTLSFingerprint(HostConnectionFlowTLSConfirmTests.presented))
        #expect(http.pairPins.isEmpty)
        #expect(model.save() == nil)
    }

    @Test("待配對的主機:依存著的位址先選好", arguments: [
        ("https://studio.tail1234.ts.net", HostPairingRoute.tailscale, ""),
        ("https://192.168.1.20:47821", .ownAddress, "192.168.1.20:47821"),
        ("https://home.example.com", .ownAddress, "home.example.com"),
    ])
    func pendingPairingPreselects(address: String, route: HostPairingRoute, text: String) async throws {
        let host = HostConfiguration(name: "Studio", connection: .https(HostServiceAddress(address)!))
        let model = try await Base.rig(shortcut: .needsPairing(host)).model
        #expect(model.pairingRoute == route)
        #expect(model.ownAddress == text)
    }

    @Test("連線方式表單:自己的網域或 IP 用表單的位址出步驟;新增時 Port 預設跟著換,自己改過的不動")
    func formRoute() async throws {
        let form = HostEditorModel(store: MemoryHostStore(), hostService: .ungated(), makeChannel: ChannelFactory().make)
        form.connectionMethod = .https
        #expect(form.pairingRoute == .tailscale)
        #expect(form.pairingSteps.compactMap(\.command) == ["purrdr tailscale set", "purrdr pair"])
        form.pairingRoute = .ownAddress
        #expect(form.port == "47821")
        #expect(form.pairingSteps.isEmpty)
        form.address = "192.168.1.20"
        #expect(form.pairingSteps.compactMap(\.command) == ["purrdr https set 192.168.1.20:47821 --listen-port 47821", "purrdr pair"])
        form.pairingRoute = .tailscale
        #expect(form.port == "443")
        #expect(form.address == "192.168.1.20")
        form.port = "9000"
        form.pairingRoute = .ownAddress
        #expect(form.port == "9000")
        #expect(form.pairingSteps.compactMap(\.command).first == "purrdr https set 192.168.1.20:9000 --listen-port 9000")
    }

    @Test("連線方式表單:編輯已存的主機與掃到的 QR code 都依位址選好,不改已存的 Port")
    func formPreselects() async throws {
        let host = HostConfiguration(name: "Studio", connection: .https(HostServiceAddress("https://home.example.com")!))
        let form = HostEditorModel(store: MemoryHostStore(), editing: host, hostService: .ungated(), makeChannel: ChannelFactory().make)
        #expect(form.pairingRoute == .ownAddress)
        #expect(form.port == "443")
        #expect(form.applyScannedCode(Self.link("https://studio.tail1234.ts.net")))
        #expect(form.pairingRoute == .tailscale)
    }

}
