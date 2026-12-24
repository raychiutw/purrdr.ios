import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 位址與 Port 欄位的值從哪裡來(跟隨、使用者輸入、掃到或已存),以及預設埠的唯一一條規則(#1627)。
@Suite("配對欄位的來源與預設埠")
@MainActor
struct PairingFieldSourceTests {
    typealias Scope = AddHostGuideNetworkScopeTests

    private func emptyForm() -> HostEditorModel {
        let form = HostEditorModel(store: MemoryHostStore(), hostService: .ungated(), makeChannel: ChannelFactory().make)
        form.connectionMethod = .https
        return form
    }

    @Test("沒改過的 Port:家裡的位址、自己位址的單一名稱用 47821,表單與引導的欄位、指令、連線位址同一個值", arguments: [
        ("192.168.1.20", HostPairingRoute.tailscale, 47821),
        ("studio.local", .tailscale, 47821),
        ("studio-mac", .ownAddress, 47821),
        ("studio-mac", .tailscale, 443),
        ("203.0.113.5", .tailscale, 443),
        ("203.0.113.5", .ownAddress, 47821),
        ("studio.tail1234.ts.net", .ownAddress, 443),
    ])
    func defaultPort(host: String, route: HostPairingRoute, port: Int) async throws {
        let form = emptyForm()
        form.pairingRoute = route
        form.address = host
        let guide = try await Scope.atPair().model
        guide.pairingRoute = route
        guide.pairAddress = host
        for (shown, entered, steps) in [
            (form.port, form.enteredHostServiceAddress, form.pairingInstructions),
            (guide.pairPort, guide.enteredHostServiceAddress, guide.pairInstructions),
        ] {
            #expect(shown == String(port))
            #expect(entered?.port == port)
            for command in steps.compactMap(\.command) where command.hasPrefix("purrdr https set") {
                #expect(command.contains("\(host):\(port) "))
            }
        }
    }

    @Test("位址種類改變時預設跟著變;使用者改過的 Port 不蓋")
    func kindChangesAndTypedPort() async throws {
        let form = emptyForm()
        let guide = try await Scope.atPair().model
        for (host, port) in [("192.168.1.20", "47821"), ("203.0.113.5", "443"), ("studio.local", "47821")] {
            form.address = host
            guide.pairAddress = host
            #expect(form.port == port)
            #expect(guide.pairPort == port)
        }
        form.port = "9000"
        guide.pairPort = "9000"
        for host in ["203.0.113.5", "192.168.1.20"] {
            form.address = host
            guide.pairAddress = host
            #expect(form.port == "9000")
            #expect(guide.pairPort == "9000")
        }
        form.pairingRoute = .ownAddress
        #expect(form.port == "9000")
    }

    @Test("掃到或存著的 Port 不套預設")
    func loadedPortStays() async throws {
        let form = emptyForm()
        #expect(form.applyScannedCode(Scope.link("https://192.168.1.20")))
        #expect(form.port == "443")
        form.address = "192.168.1.21"
        #expect(form.port == "443")
        let guide = try await Scope.atPair().model
        guide.applyScannedCode(Scope.link("https://192.168.1.20"))
        #expect(guide.pairPort == "443")
        let saved = HostConfiguration(name: "Studio", connection: .https(HostServiceAddress("https://192.168.1.20")!))
        let editor = HostEditorModel(store: MemoryHostStore(), editing: saved, hostService: .ungated(), makeChannel: ChannelFactory().make)
        #expect(editor.port == "443")
        #expect(editor.enteredHostServiceAddress?.url == saved.hostService?.url)
    }

    @Test("清空手動欄:刪字時不立刻填回,步驟換成說明;改上面那一欄就恢復跟隨")
    func clearedFieldResumes() async throws {
        let model = try await Scope.atPair().model
        model.pairingRoute = .ownAddress
        model.ownAddress = "192.168.1.20"
        model.pairAddress = ""
        model.pairPort = ""
        #expect(model.pairAddress == "")
        #expect(model.pairPort == "")
        #expect(model.pairInstructions.isEmpty)
        #expect(model.showsPairingRoute)
        #expect(model.stepsHint?.isEmpty == false)
        model.ownAddress = "192.168.1.21"
        #expect(model.pairAddress == "192.168.1.21")
        #expect(model.pairPort == "47821")
        #expect(!model.pairInstructions.isEmpty)
        #expect(model.stepsHint == nil)
    }

    @Test("還沒填位址時步驟的位置有說明")
    func emptyAddressHasHint() async throws {
        let model = try await Scope.atPair().model
        #expect(model.stepsHint == nil)
        model.pairingRoute = .ownAddress
        #expect(model.stepsHint?.isEmpty == false)
    }

    @Test("掃到的值剛好等於跟著上面走的值,也記成掃到的:換選項後還在")
    func scannedSameAsFollowed() async throws {
        let model = try await Scope.atPair().model
        model.pairingRoute = .ownAddress
        model.ownAddress = "192.168.1.20"
        #expect(model.applyScannedCode(Scope.link("https://192.168.1.20:47821")))
        model.returnToPairing()
        model.pairingRoute = .tailscale
        #expect(model.pairAddress == "192.168.1.20")
        #expect(model.pairPort == "47821")
    }

    @Test("已存或掃到的預設埠:換到 SSH 再換回、或重寫同一個連線方式,都還是那個埠")
    func loadedDefaultPortSurvivesMethodChanges() async throws {
        let saved = HostConfiguration(name: "Studio", connection: .https(HostServiceAddress("https://192.168.1.20")!))
        let editor = HostEditorModel(store: MemoryHostStore(), editing: saved, hostService: .ungated(), makeChannel: ChannelFactory().make)
        let scanned = emptyForm()
        #expect(scanned.applyScannedCode(Scope.link("https://192.168.1.20")))
        for form in [editor, scanned] {
            form.connectionMethod = .https
            #expect(form.port == "443")
            form.connectionMethod = .openSSH
            #expect(form.port == "22")
            form.connectionMethod = .tailscaleSSH
            #expect(form.port == "22")
            form.connectionMethod = .https
            #expect(form.port == "443")
        }
    }

    @Test("只清空 Port:步驟位置請使用者填 Port,填回就看到步驟")
    func clearedPortHint() async throws {
        let model = try await Scope.atPair().model
        model.pairingRoute = .ownAddress
        model.pairAddress = "192.168.1.20"
        model.pairPort = ""
        #expect(model.pairInstructions.isEmpty)
        #expect(model.stepsHint == "Enter the port under Enter It Manually to see the steps.")
        model.pairPort = "47821"
        #expect(model.stepsHint == nil)
        #expect(!model.pairInstructions.isEmpty)
    }
}
