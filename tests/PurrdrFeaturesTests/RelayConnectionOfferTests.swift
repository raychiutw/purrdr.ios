import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

@testable import PurrdrFeatures

/// 既有主機的中繼入口(#1375):新增連線方式可選中繼、中繼那組可換服務與重新配對;一律走中繼自己的流程,不經 HTTPS／SSH。
@Suite("既有主機的中繼連線入口")
struct RelayConnectionOfferTests {
    static func host(withRelay: Bool) throws -> HostConfiguration {
        var host = HostConfiguration(name: "書房主機", connection: .https(try #require(HostServiceAddress("study.tail1234.ts.net"))))
        if withRelay {
            let address = try #require(
                RelayAddress(keyHash: String(repeating: "11", count: 32), hostPublicKey: String(repeating: "ab", count: 32),
                    relayURL: "https://purrdr-relay.mysub.workers.dev"))
            host = host.addingConnection(.relay(address))
        }
        return host
    }

    @Test("新增連線方式可選中繼:這台主機還沒有中繼那一組、手機有中繼服務")
    func offeredWhenAdding() throws {
        #expect(RelayConnectionOffer.canOfferWhenAdding(try Self.host(withRelay: false), hasRelayServices: true))
        #expect(!RelayConnectionOffer.canOfferWhenAdding(try Self.host(withRelay: false), hasRelayServices: false))
        #expect(!RelayConnectionOffer.canOfferWhenAdding(try Self.host(withRelay: true), hasRelayServices: true))
    }

    @Test("有中繼那一組才能換服務或重新配對")
    func replaceNeedsARelayEntry() throws {
        #expect(!RelayConnectionOffer.canReplace(try Self.host(withRelay: false)))
        #expect(RelayConnectionOffer.canReplace(try Self.host(withRelay: true)))
    }
}
