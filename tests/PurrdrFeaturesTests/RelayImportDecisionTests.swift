import Foundation
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 從外部開啟的配對 QR code 怎麼走(#1045):中繼可用就只走中繼配對;不可用說明原因;沒有中繼欄位維持 HTTPS。
@MainActor
@Suite("純中繼配對:QR code 的走法")
struct RelayImportDecisionTests {
    static let relayLink = URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA&relay_key_hash=\(RelayPairingModelTests.keyHash)&host_fingerprint=\(RelayPairingModelTests.fingerprint)")!
    static let plainLink = URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA")!

    @Test("帶中繼欄位且入口可用:直接中繼配對(不經 HTTPS 頁、不消耗配對碼)")
    func relayAvailablePairsDirectly() throws {
        let decision = RelayImportDecision.decide(link: Self.relayLink, isSignedIn: true, relayAvailable: true)

        guard case .pair(let invitation) = decision else {
            Issue.record("應該直接中繼配對")
            return
        }
        #expect(invitation.relay?.keyHash == RelayPairingModelTests.keyHash)
        #expect(invitation.pairingCode == "K7QM-2XPA")
    }

    @Test("帶中繼欄位但沒登入:說明要登入,不落到 HTTPS 配對")
    func signedOutIsBlockedWithSignIn() {
        #expect(RelayImportDecision.decide(link: Self.relayLink, isSignedIn: false, relayAvailable: false) == .blocked(.signInRequired))
    }

    @Test("帶中繼欄位但帳號沒開通:說明原因,引導改用 HTTPS 或 SSH")
    func notEnabledIsBlocked() {
        let decision = RelayImportDecision.decide(link: Self.relayLink, isSignedIn: true, relayAvailable: false)

        #expect(decision == .blocked(.notEnabled))
        #expect(RelayPairingProblem.notEnabled.suggestsOtherMethods)
    }

    @Test("沒有中繼欄位(或不是配對連結):維持原本的 HTTPS 配對")
    func withoutRelayFieldsIsOrdinaryPairing() {
        for available in [true, false] {
            #expect(RelayImportDecision.decide(link: Self.plainLink, isSignedIn: true, relayAvailable: available) == .notRelay)
        }
        let share = URL(string: "purrdr://host?d=abc")!
        #expect(RelayImportDecision.decide(link: share, isSignedIn: true, relayAvailable: true) == .notRelay)
    }

    @Test("isRelayLink:只看有沒有中繼欄位")
    func isRelayLinkOnlyLooksAtRelayFields() {
        #expect(RelayImportDecision.isRelayLink(Self.relayLink))
        #expect(!RelayImportDecision.isRelayLink(Self.plainLink))
        #expect(!RelayImportDecision.isRelayLink(URL(string: "purrdr://host?d=abc")!))
    }

    @Test("主機清單接上:未接會員狀態(預設)的帶中繼欄位連結是「請先登入」,不走 HTTPS")
    func hostsModelDefaultBlocksRelayLinks() {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)

        #expect(hosts.screens.relayImportDecision(for: Self.relayLink) == .blocked(.signInRequired))
        #expect(hosts.screens.relayImportDecision(for: Self.plainLink) == .notRelay)
    }

    @Test("已登入且開通:主機清單的判斷是直接配對")
    func hostsModelWithMember() {
        let hosts = HostsModel(
            store: MemoryHostStore(), demoChannel: InertHostChannel(), relayAvailability: { true }, makeChannel: ChannelFactory().make)
        hosts.relayMember = { Member(id: "m1", identities: [], relayMode: true) }

        guard case .pair = hosts.screens.relayImportDecision(for: Self.relayLink) else {
            Issue.record("應該直接中繼配對")
            return
        }
    }
}
