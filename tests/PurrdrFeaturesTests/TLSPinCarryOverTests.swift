import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 指紋跟著位址走(purrdr.ios#1568):掃 QR、編輯、同步都不能把已釘的 TLS 指紋弄丟,也不能把它套到別的位址上。
@MainActor
@Suite("TLS 指紋跟著位址")
struct TLSPinCarryOverTests {
    static let pin = TLSKeyFingerprint(base64URL: "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY")!
    static let link = "purrdr://pair?address=https%3A%2F%2F203.0.113.5%3A47821&code=K7QM-2XPA&tf=TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY"

    static func newEditor() -> HostEditorModel {
        HostEditorModel(store: MemoryHostStore(), hostService: HostServiceConnections().access(), makeChannel: ChannelFactory().make)
    }

    @Test("編輯器掃到帶 tf 的 QR:組出的位址帶指紋")
    func editorScanKeepsPin() {
        let model = Self.newEditor()

        #expect(model.applyScannedCode(Self.link))

        #expect(model.enteredHostServiceAddress?.url.absoluteString == "https://203.0.113.5:47821")
        #expect(model.enteredHostServiceAddress?.tlsPin == Self.pin)
    }

    @Test("編輯器掃碼後改了位址:指紋不再適用")
    func editorChangingAddressDropsPin() {
        let model = Self.newEditor()
        _ = model.applyScannedCode(Self.link)

        model.address = "198.51.100.7"

        #expect(model.enteredHostServiceAddress?.tlsPin == nil)
    }

    @Test("編輯已釘指紋的主機:位址沒動就沒有變更,組出的位址仍帶指紋")
    func editingPinnedHostKeepsPin() throws {
        var address = try #require(HostServiceAddress("https://203.0.113.5:47821"))
        address.tlsPin = Self.pin
        let host = HostConfiguration(name: "Studio", hostService: address)

        let model = HostEditorModel(
            store: MemoryHostStore(), editing: host, hostService: HostServiceConnections().access(), makeChannel: ChannelFactory().make)

        #expect(model.enteredHostServiceAddress == address)
        #expect(!model.hasChanges)
    }

    @Test("新增主機引導掃到帶 tf 的 QR:位址帶指紋")
    func guideScanKeepsPin() async throws {
        let model = AddHostGuideModel(
            store: MemoryHostStore(), hostService: HostServiceConnections().access(), makeChannel: ChannelFactory().make)
        model.choose(.macOS)
        model.choose(.https)
        model.advance()
        model.advance()

        #expect(model.applyScannedCode(Self.link))

        #expect(model.enteredHostServiceAddress?.tlsPin == Self.pin)
    }

    @Test("後台同步沒有指紋欄位:位址沒變時保留這支裝置已釘的指紋,也不要求重新確認")
    func syncKeepsLocalPin() throws {
        var address = try #require(HostServiceAddress("https://203.0.113.5:47821"))
        address.tlsPin = Self.pin
        let existing = HostConfiguration(name: "Studio", hostService: address)
        let synced = SyncedHost(
            id: existing.id, name: "Studio renamed", endpoint: address.legacyEndpoint, connectionMethod: .https, hostKeyPin: nil,
            hostService: try #require(HostServiceAddress("https://203.0.113.5:47821")), modifiedAt: Date(timeIntervalSince1970: 0))

        let applied = try #require(synced.applied(to: existing))

        #expect(applied.name == "Studio renamed")
        #expect(applied.hostService?.tlsPin == Self.pin)
        #expect(!applied.needsReconfirmation)
    }

    @Test("後台同步換了位址:不沿用舊位址的指紋")
    func syncDropsPinForDifferentAddress() throws {
        var address = try #require(HostServiceAddress("https://203.0.113.5:47821"))
        address.tlsPin = Self.pin
        let existing = HostConfiguration(name: "Studio", hostService: address)
        let moved = try #require(HostServiceAddress("https://198.51.100.7:47821"))
        let synced = SyncedHost(
            id: existing.id, name: "Studio", endpoint: moved.legacyEndpoint, connectionMethod: .https, hostKeyPin: nil,
            hostService: moved, modifiedAt: Date(timeIntervalSince1970: 0))

        let applied = try #require(synced.applied(to: existing))

        #expect(applied.hostService?.tlsPin == nil)
    }
}
