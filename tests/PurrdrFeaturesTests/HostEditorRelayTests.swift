import Foundation
import PurrdrCore
import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 編輯主機頁的中繼模式(#979):只對開通的會員出現;選了就顯示公司主機監控提醒;已存的中繼主機不受會員狀態影響。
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

    @Test("0.58.0:主機清單的中繼閘門預設關,app 組裝也不接開通狀態(#1067)")
    func gateStaysClosedInThisRelease() throws {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)
        #expect(hosts.relayAvailability() == false)

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let assembly = try String(contentsOf: root.appendingPathComponent("src/App/Purrdr/AppAssembly.swift"), encoding: .utf8)
        let assigned = assembly.split(separator: "\n").contains { line in
            !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && line.contains("relayAvailability =")
        }
        #expect(!assigned, "編輯器還沒有中繼啟用動作,先不要接 relayAvailability")
    }

    @Test("開通的會員:中繼模式與其他方式並列,排在最後")
    func shownWhenAvailable() {
        let model = Self.editor()
        model.relayAvailable = true

        #expect(model.selectableMethods == [.tailscaleSSH, .openSSH, .https, .relay])
    }

    @Test("選中繼模式:不問位址、Port 或配對碼")
    func fields() {
        let model = Self.editor()
        model.relayAvailable = true

        model.connectionMethod = .relay
        #expect(model.connectionFields.isEmpty)
        #expect(model.canUpdateHerdr == false)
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
