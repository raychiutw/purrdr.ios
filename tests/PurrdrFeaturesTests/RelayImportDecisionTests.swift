import Foundation
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 從外部開啟的配對 QR code 怎麼走(#1045、purrdr.host#ADR-0032):帶中繼欄位就只走中繼配對(不需要登入或權杖);沒有中繼欄位維持 HTTPS。
@MainActor
@Suite("純中繼配對:QR code 的走法")
struct RelayImportDecisionTests {
    static let relayLink = URL(string: "purrdr://pair?address=&code=K7QM-2XPA" + RelayPairingModelTests.relayFields)!
    static let relayLinkWithAddress = URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA" + RelayPairingModelTests.relayFields)!
    static let plainLink = URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA")!

    @Test("帶中繼欄位:直接中繼配對(不經 HTTPS 頁、不消耗配對碼)")
    func relayLinkPairsDirectly() throws {
        for link in [Self.relayLink, Self.relayLinkWithAddress] {
            guard case .pair(let invitation) = RelayImportDecision.decide(link: link) else {
                Issue.record("應該直接中繼配對")
                return
            }
            #expect(invitation.relay?.keyHash == RelayPairingModelTests.keyHash)
            #expect(invitation.pairingCode == "K7QM-2XPA")
        }
    }

    @Test("只靠中繼的主機(address 是空值)的 QR 也是中繼配對")
    func emptyAddressStillRelay() {
        #expect(RelayImportDecision.isRelayLink(Self.relayLink))
    }

    @Test("沒有中繼欄位(或不是配對連結):維持原本的 HTTPS 配對")
    func withoutRelayFieldsIsOrdinaryPairing() {
        #expect(RelayImportDecision.decide(link: Self.plainLink) == .notRelay)
        #expect(RelayImportDecision.decide(link: URL(string: "purrdr://host?d=abc")!) == .notRelay)
    }

    @Test("isRelayLink:只看有沒有中繼欄位")
    func isRelayLinkOnlyLooksAtRelayFields() {
        #expect(RelayImportDecision.isRelayLink(Self.relayLinkWithAddress))
        #expect(!RelayImportDecision.isRelayLink(Self.plainLink))
        #expect(!RelayImportDecision.isRelayLink(URL(string: "purrdr://host?d=abc")!))
    }

    @Test("主機清單的判斷與會員狀態無關:沒登入的手機也直接配對")
    func hostsModelPairsWithoutMember() {
        let hosts = HostsModel(store: MemoryHostStore(), demoChannel: InertHostChannel(), makeChannel: ChannelFactory().make)

        guard case .pair = hosts.screens.relayImportDecision(for: Self.relayLink) else {
            Issue.record("應該直接中繼配對")
            return
        }
        #expect(hosts.screens.relayImportDecision(for: Self.plainLink) == .notRelay)
    }
}
