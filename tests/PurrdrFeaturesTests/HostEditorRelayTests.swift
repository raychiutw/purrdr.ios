import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 編輯主機頁的中繼模式(#979):只對開通的會員出現;選了就顯示公司主機監控提醒;已存的中繼主機不受會員狀態影響。
/// 測試裡可改的會員狀態(閉包讀它,不捕獲後再改區域變數)。
@MainActor
final class MemberBox {
    var member: Member?
}

@MainActor
@Suite("編輯主機:中繼模式")
struct HostEditorRelayTests {
    static func editor(editing: HostConfiguration? = nil) -> HostEditorModel {
        HostEditorModel(
            store: MemoryHostStore(), editing: editing, hostService: HostServiceConnections().access(), makeChannel: ChannelFactory().make)
    }

    static func relayHost() -> HostConfiguration {
        HostConfiguration(
            name: "Studio",
            connection: .relay(RelayAddress(keyHash: String(repeating: "ab", count: 32), hostPublicKey: String(repeating: "cd", count: 32))!))
    }

    @Test("沒開通(或未登入):可選的連線方式不含中繼模式")
    func hiddenByDefault() {
        let model = Self.editor()

        #expect(model.selectableMethods == [.tailscaleSSH, .openSSH, .https])
    }

    @Test("主機清單的中繼閘門預設關:沒接會員狀態(預設)就看不到任何中繼入口")
    func gateClosedByDefault() {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)

        #expect(hosts.relayAvailability() == false)
        #expect(hosts.relayMember() == nil)
        #expect(hosts.screens.makeRelayPairing() == nil)
        #expect(hosts.screens.makeEditor().selectableMethods == [.tailscaleSSH, .openSSH, .https])
    }

    @Test("閘門跟會員狀態走:開通才開,未登入或未開通都關;編輯器不因此多出還沒有啟用動作的「中繼模式」(#1067)")
    func gateFollowsMember() {
        let enabled = Member(id: "m1", identities: [], relayMode: true)
        let notEnabled = Member(id: "m2", identities: [], relayMode: false)
        let box = MemberBox()
        let hosts = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(),
            relayAvailability: { RelayModeAvailability.isAvailable(for: box.member) }, makeChannel: ChannelFactory().make)

        #expect(hosts.relayAvailability() == false)
        box.member = notEnabled
        #expect(hosts.relayAvailability() == false)
        box.member = enabled
        #expect(hosts.relayAvailability() == true)
        #expect(hosts.screens.makeEditor().selectableMethods == [.tailscaleSSH, .openSSH, .https])
        box.member = nil
        #expect(hosts.relayAvailability() == false)
    }

    @Test("app 組裝:relayAvailability 與 relayMember 接到會員 model,不再固定關閉")
    func assemblyWiresMemberGate() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let assembly = try String(contentsOf: root.appendingPathComponent("src/App/Purrdr/AppAssembly.swift"), encoding: .utf8)
        let code = assembly.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")

        #expect(code.contains("relayAvailability: { member.relayModeAvailable }"))
        #expect(code.contains("hosts.relayMember"))
    }

    static func httpsHost() throws -> HostConfiguration {
        HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net")))
    }

    /// 編輯已存主機用的編輯器,附上假的啟用流程。
    static func activationEditor(host: HostConfiguration, available: Bool = true, attached: Bool = true) -> HostEditorModel {
        let model = editor(editing: host)
        model.relayAvailable = available
        if attached { model.relayActivation = RelayActivationModelTests.model(host: host).model }
        return model
    }

    @Test("編輯已存主機、會員開通:中繼模式與其他方式並列,排在最後")
    func shownWhenAvailable() throws {
        let model = Self.activationEditor(host: try Self.httpsHost())

        #expect(model.selectableMethods == [.tailscaleSSH, .openSSH, .https, .relay])
    }

    @Test("沒開通(或未登入):編輯已存主機也完全看不到中繼模式")
    func hiddenWhenUnavailable() throws {
        let model = Self.activationEditor(host: try Self.httpsHost(), available: false)

        #expect(model.selectableMethods == [.tailscaleSSH, .openSSH, .https])
    }

    @Test("新增主機的編輯器不列中繼模式(新增走引導的「用中繼配對」);沒有啟用流程時也不列")
    func notOfferedWithoutActivation() throws {
        let adding = Self.editor()
        adding.relayAvailable = true
        #expect(adding.selectableMethods == [.tailscaleSSH, .openSSH, .https])

        let noRuntime = Self.activationEditor(host: try Self.httpsHost(), attached: false)
        #expect(noRuntime.selectableMethods == [.tailscaleSSH, .openSSH, .https])
    }

    @Test("選了中繼模式:不問位址、Port 或配對碼,不能用一般的儲存(啟用有自己的主要按鈕,它內含連線測試,通過才存,見 RelayActivationModelTests)")
    func fields() throws {
        let model = Self.activationEditor(host: try Self.httpsHost())

        model.connectionMethod = .relay
        #expect(model.connectionFields.isEmpty)
        #expect(model.canUpdateHerdr == false)
        #expect(model.isChoosingRelayActivation)
        #expect(model.canSave == false)
        // 沒改名稱或圖示:離開時不問要不要放棄。
        #expect(model.hasChanges == false)
    }

    @Test("選了中繼模式又改名:離開前會問要不要放棄,但不能經連線測試儲存")
    func renameWhileChoosingRelay() throws {
        let model = Self.activationEditor(host: try Self.httpsHost())
        model.connectionMethod = .relay
        model.name = "Studio"

        #expect(model.hasChanges)
        #expect(model.canSave == false)
    }

    @Test("啟用完成後(#1205):名稱、圖示與連線方式鎖住(主機已存下,改了不會套用);完成前與已存的中繼主機照常可改")
    func fieldsLockOnceActivationDone() async throws {
        let model = Self.activationEditor(host: try Self.httpsHost())
        #expect(model.isIdentityLocked == false)
        model.connectionMethod = .relay
        #expect(model.isIdentityLocked == false)

        await model.relayActivation?.activate(name: "Mac")
        #expect(model.relayActivation?.phase == .done)
        #expect(model.isIdentityLocked)

        // 已存的中繼主機沒有啟用流程,名稱與圖示照常可改。
        #expect(Self.editor(editing: Self.relayHost()).isIdentityLocked == false)
    }

    @Test("已存的中繼主機:不是在選啟用,只能改名稱與圖示(不經連線測試)")
    func existingRelayHostRenamesOnly() {
        let host = Self.relayHost()
        let model = Self.editor(editing: host)

        #expect(model.isChoosingRelayActivation == false)
        #expect(model.canSave == false)
        model.name = "Renamed"
        #expect(model.canSave)
        #expect(model.changesOnlyAppearance)
    }

    @Test("已存的中繼主機:即使會員狀態暫時查不到,編輯時仍選得到自己的連線方式")
    func existingRelayHostKeepsItsMethod() {
        let model = Self.editor(editing: Self.relayHost())

        #expect(model.relayAvailable == false)
        #expect(model.selectableMethods.contains(.relay))
        #expect(model.connectionMethod == .relay)
    }

    @Test("沒開通的會員既有的主機不受影響:HTTPS 主機照常")
    func existingHostsUnaffected() throws {
        let https = HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net")))
        let model = Self.editor(editing: https)

        #expect(model.selectableMethods == [.tailscaleSSH, .openSSH, .https])
        #expect(model.connectionMethod == .https)
    }
}
