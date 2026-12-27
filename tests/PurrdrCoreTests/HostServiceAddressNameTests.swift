import Foundation
import Testing

@testable import PurrdrCore

@Suite("主機服務位址的名稱寫法")
struct HostServiceAddressNameTests {
    @Test("尾點與中文網域正規化成一種寫法", arguments: [
        ("studio.tail1234.ts.net.", "https://studio.tail1234.ts.net"),
        ("https://Home.Example.com.:8443/", "https://home.example.com:8443"),
        ("家.example.com", "https://xn--fct.example.com"),
        ("中文.台灣:8443", "https://xn--fiq228c.xn--kpry57d:8443"),
    ])
    func normalizes(text: String, expected: String) {
        #expect(HostServiceAddress(text)?.url.absoluteString == expected)
    }

    @Test("同一台的不同寫法沿用釘住的指紋;存著的舊寫法讀回來也是正規化的")
    func samePinAndStored() throws {
        var pinned = try #require(HostServiceAddress("家.example.com"))
        pinned.tlsPin = TLSKeyFingerprint(digest: Data(repeating: 1, count: 32))
        #expect(HostServiceAddress("xn--fct.example.com.")?.carryingTLSPin(of: pinned).tlsPin == pinned.tlsPin)
        let stored = try JSONDecoder().decode(HostServiceAddress.self, from: Data(#""https://studio.tail1234.ts.net.""#.utf8))
        #expect(stored.url.absoluteString == "https://studio.tail1234.ts.net")
    }
}
