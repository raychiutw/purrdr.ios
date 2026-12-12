import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 編輯主機頁的中繼模式(#979、purrdr.host#329):新增主機與沒有中繼設定的主機看不到中繼模式選項(新增走引導的「中繼模式」);
/// 已存的中繼主機只能改名稱與圖示。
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

    @Test("新增主機的編輯器:可選的連線方式不含中繼模式(新增走引導的「中繼模式」)")
    func notOfferedWhenAdding() {
        #expect(Self.editor().selectableMethods == [.tailscaleSSH, .openSSH, .https])
    }

    @Test("沒有中繼服務清單的組合(預設):沒有中繼引導,編輯器也不列中繼模式")
    func noRelaySetupByDefault() {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)

        #expect(hosts.screens.makeRelayPairing() == nil)
        #expect(hosts.screens.makeRelaySetup() == nil)
        #expect(hosts.screens.makeEditor().selectableMethods == [.tailscaleSSH, .openSSH, .https])
    }

    @Test("app 組裝:中繼服務清單接到主機清單,不依會員狀態開關")
    func assemblyWiresRelayServices() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let assembly = try String(contentsOf: root.appendingPathComponent("src/App/Purrdr/AppAssembly.swift"), encoding: .utf8)
        let code = assembly.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")

        #expect(code.contains("hosts.relayServices = environment.relayBinding"))
        #expect(!code.contains("relayModeAvailable"))
        #expect(!code.contains("relayMember"))
    }

    @Test("選了中繼模式的已存主機:不問位址、Port 或配對碼")
    func fields() {
        let model = Self.editor(editing: Self.relayHost())

        #expect(model.connectionMethod == .relay)
        #expect(model.connectionFields.isEmpty)
        #expect(model.canUpdateHerdr == false)
    }

    @Test("已存的中繼主機:只能改名稱與圖示(不經連線測試)")
    func existingRelayHostRenamesOnly() {
        let model = Self.editor(editing: Self.relayHost())

        #expect(model.canSave == false)
        #expect(model.hasChanges == false)
        model.name = "Renamed"
        #expect(model.canSave)
        #expect(model.hasChanges)
        #expect(model.changesOnlyAppearance)
    }

    @Test("已存的中繼主機:編輯時選得到自己的連線方式")
    func existingRelayHostKeepsItsMethod() {
        let model = Self.editor(editing: Self.relayHost())

        #expect(model.selectableMethods.contains(.relay))
        #expect(model.connectionMethod == .relay)
    }

    @Test("既有的 HTTPS 主機不受影響")
    func existingHostsUnaffected() throws {
        let https = HostConfiguration(name: "Mac", hostService: try #require(HostServiceAddress("mac.tail1234.ts.net")))
        let model = Self.editor(editing: https)

        #expect(model.selectableMethods == [.tailscaleSSH, .openSSH, .https])
        #expect(model.connectionMethod == .https)
    }
}
