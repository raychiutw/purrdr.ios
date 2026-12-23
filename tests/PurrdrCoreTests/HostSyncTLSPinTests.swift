import Foundation
@testable import PurrdrCore
import Testing

/// 後台同步沒有 TLS 指紋欄位(purrdr.ios#1568):同步不能把這支裝置已釘的指紋弄丟,也不能套到別的位址上。
@Suite("TLS 指紋與後台同步")
struct HostSyncTLSPinTests {
    static let pin = TLSKeyFingerprint(base64URL: "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY")!

    @Test("後台同步沒有指紋欄位:位址沒變時保留這支裝置已釘的指紋,也不要求重新確認")
    func syncKeepsLocalPin() throws {
        var address = try #require(HostServiceAddress("https://203.0.113.5:47821"))
        address.tlsPin = Self.pin
        let existing = HostConfiguration(name: "Studio", hostService: address)
        let unpinned = try #require(HostServiceAddress("https://203.0.113.5:47821"))
        let synced = SyncedHost(
            id: existing.id, name: "Studio renamed", endpoint: address.legacyEndpoint, connectionMethod: .https, hostKeyPin: nil,
            hostService: unpinned, modifiedAt: Date(timeIntervalSince1970: 0))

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
