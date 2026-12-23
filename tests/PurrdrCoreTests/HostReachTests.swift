@testable import PurrdrCore
import Testing

@Suite("位址能在哪裡用(#1629)")
struct HostReachTests {
    @Test("分類:同一個網路、經 Tailscale、任何地方;判斷不準時是 nil", arguments: [
        ("192.168.0.2", HostReach.sameNetwork), ("10.1.2.3", .sameNetwork), ("172.16.0.1", .sameNetwork), ("172.31.255.1", .sameNetwork),
        ("169.254.1.1", .sameNetwork), ("127.0.0.1", .sameNetwork), ("localhost", .sameNetwork), ("studio.local", .sameNetwork),
        ("Studio.LOCAL.", .sameNetwork), ("router.lan", .sameNetwork), ("mac.home", .sameNetwork), ("nas.home.arpa", .sameNetwork),
        ("nas.internal", .sameNetwork), ("build.corp", .sameNetwork), ("fd12:3456::1", .sameNetwork), ("[fe80::1]", .sameNetwork),
        ("100.64.0.1", .tailscale), ("100.127.255.254", .tailscale), ("mac.tail1234.ts.net", .tailscale), ("fd7a:115c:a1e0::1", .tailscale),
        ("8.8.8.8", .anywhere), ("172.32.0.1", .anywhere), ("100.63.0.1", .anywhere), ("100.128.0.1", .anywhere),
        ("home.example.com", .anywhere), ("10.example.com", .anywhere),
        ("my-mac", nil), ("", nil), ("  ", nil), ("2001:db8::1", nil), ("::ffff:8.8.8.8", nil), ("192.168.1", nil), ("999.1.1.1", nil),
    ] as [(String, HostReach?)])
    func classify(host: String, expected: HostReach?) {
        #expect(HostReach(host: host) == expected)
    }

    @Test("外部位址:收對外 IP、網域、IPv6,可帶埠與 https://", arguments: [
        ("203.0.113.5", "203.0.113.5", nil), (" https://Home.Example.com/ ", "home.example.com", nil),
        ("home.example.com:8443", "home.example.com", 8443), ("[2001:db8::1]:47821", "2001:db8::1", 47821), ("2001:db8::1", "2001:db8::1", nil),
        ("home.example.com.", "home.example.com", nil), ("https://Home.Example.com.:8443/", "home.example.com", 8443),
        ("家.example.com", "xn--fct.example.com", nil), ("中文.台灣:8443", "xn--fiq228c.xn--kpry57d", 8443), ("bücher.de", "xn--bcher-kva.de", nil),
    ] as [(String, String, Int?)])
    func acceptsPublicAddress(text: String, host: String, port: Int?) throws {
        let address = try HostPublicAddress(text)
        #expect(address.host == host)
        #expect(address.port == port)
    }

    @Test("外部位址:格式不對的一律擋下,不會進到指令", arguments: [
        "", "studio", "http://home.example.com", "home.example.com/path", "a@example.com", "home.example.com?x=1", "home.example.com#x",
        "home.example.com;rm -rf ~", "$(id).example.com", "`id`.example.com", "home.example.com'", "home.example.com && ls", "home example.com",
        "home.example.com\nid", "-a.example.com", "a-.example.com", "a..example.com", "家;rm.example.com", "家$(id).com", "家.com'", "a@家.com", "家.com/path", "家 .com", "家%41.com", "-家.com", "home..", ".",
        "home.example.com:0", "home.example.com:65536",
        "home.example.com:", "home.example.com:4a", "[2001:db8::1", "[2001:db8::1]x", "2001:db8:::1", "203.0.113.256", "203.0.113", "1.2.3.4.5",
    ])
    func rejectsInvalid(text: String) {
        #expect(throws: HostPublicAddress.Problem.invalid) { try HostPublicAddress(text) }
    }

    @Test("外部位址填了出門連不到的:說明是哪一種")
    func rejectsUnreachableOutside() {
        #expect(throws: HostPublicAddress.Problem.sameNetwork) { try HostPublicAddress("192.168.1.20:47821") }
        #expect(throws: HostPublicAddress.Problem.tailscale) { try HostPublicAddress("studio.tail1234.ts.net") }
        // 尾點與非英文名稱先正規化,分類照舊。
        #expect(throws: HostPublicAddress.Problem.sameNetwork) { try HostPublicAddress("studio.local.") }
        #expect(throws: HostPublicAddress.Problem.sameNetwork) { try HostPublicAddress("家.local") }
    }

    @Test("指令一律帶監聽埠;IPv6 加引號,zsh 與 PowerShell 都不會展開方括號")
    func command() throws {
        #expect(
            HostServiceCommand.userPublicAddressSet(try HostPublicAddress("203.0.113.5"), listenPort: 47_821)
                == "purrdr https set 203.0.113.5:47821 --listen-port 47821")
        #expect(
            HostServiceCommand.userPublicAddressSet(try HostPublicAddress("home.example.com:443"), listenPort: 8443)
                == "purrdr https set home.example.com:443 --listen-port 8443")
        #expect(
            HostServiceCommand.userPublicAddressSet(try HostPublicAddress("2001:db8::1"), listenPort: 47_821)
                == "purrdr https set '[2001:db8::1]:47821' --listen-port 47821")
    }

    @Test("自己的位址:家裡的與對外的都收,分得出要不要路由器", arguments: [
        ("192.168.1.20", "192.168.1.20", HostOwnAddress.Scope.sameNetwork), ("studio.local.", "studio.local", .sameNetwork),
        ("studio-mac", "studio-mac", .singleName), ("家.local", "xn--fct.local", .sameNetwork), ("fd12:3456::1", "fd12:3456::1", .sameNetwork),
        ("203.0.113.5", "203.0.113.5", .anywhere), ("https://Home.Example.com:8443/", "home.example.com", .anywhere),
        ("2001:db8::1", "2001:db8::1", .anywhere),
    ] as [(String, String, HostOwnAddress.Scope)])
    func acceptsOwnAddress(text: String, host: String, scope: HostOwnAddress.Scope) throws {
        let address = try HostOwnAddress(text)
        #expect(address.host == host)
        #expect(address.scope == scope)
        #expect(address.needsRouter == (scope == .anywhere))
    }

    @Test("自己的位址:格式不對的一律擋下(含看起來像家裡名稱的),不會進到指令", arguments: [
        "", "a;rm -rf ~.local", "$(id).lan", "`id`", "a b", "studio'", "192.168.1", "999.1.1.1", "-studio", "12", "192.168.1.20;id",
    ])
    func rejectsInvalidOwnAddress(text: String) {
        #expect(throws: HostOwnAddress.Problem.invalid) { try HostOwnAddress(text) }
    }

    @Test("自己的位址填了 Tailscale 的:請改選 Tailscale")
    func ownAddressRejectsTailscale() {
        #expect(throws: HostOwnAddress.Problem.tailscale) { try HostOwnAddress("100.101.102.103") }
        #expect(throws: HostOwnAddress.Problem.tailscale) { try HostOwnAddress("studio.tail1234.ts.net") }
    }

}
