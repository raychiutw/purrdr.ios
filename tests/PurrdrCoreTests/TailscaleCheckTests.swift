import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// Tailscale SSH check mode:從 SSH 認證橫幅認出重新驗證的網址。
@Suite("Tailscale SSH check mode 橫幅")
struct TailscaleCheckBannerTests {
    static let page = "https://login.tailscale.com/a/1a2b3c4d5e6f7"

    @Test("check mode 的橫幅：取出官方登入網址")
    func findsAuthenticationURL() {
        let banner = Fixtures.tailscaleBanner("check-mode.banner.txt")

        #expect(TailscaleCheck.signIn(inBanner: banner) == .official(URL(string: Self.page)!))
    }

    @Test("官方登入頁的判定和主機的連線套件相同:整個字詞是固定開頭加代碼,沒提到 authenticate 也算", arguments: [
        "https://login.tailscale.com/a/l1a2b3c4d5",
        "Sign in: https://login.tailscale.com/a/A-b_9\r\n",
        "https://login.tailscale.com/a/" + String(repeating: "x", count: 128),
    ])
    func acceptsOfficialPage(banner: String) throws {
        let address = try #require(banner.split(whereSeparator: \.isWhitespace).last)
        let url = try #require(URL(string: String(address)))
        #expect(TailscaleCheck.signIn(inBanner: banner) == .official(url))
    }

    @Test("偽裝成官方網址的一律不能用,也不顯示成可開啟", arguments: [
        "http://login.tailscale.com/a/l1a2b3c4d5",
        "HTTPS://LOGIN.TAILSCALE.COM/a/l1a2b3c4d5",
        "https://Login.Tailscale.com/a/l1a2b3c4d5",
        "https://login.tailscale.com.example.com/a/l1a2b3c4d5",
        "https://evil.login.tailscale.com/a/l1a2b3c4d5",
        "https://login-tailscale.com/a/l1a2b3c4d5",
        "https://login.tailscale.com./a/l1a2b3c4d5",
        "https://login.tailscale.com@example.com/a/l1a2b3c4d5",
        "https://me" + "@login.tailscale.com/a/l1a2b3c4d5",
        "https://login.tailscale.com:8443/a/l1a2b3c4d5",
        "https://login.tailscale.com:443/a/l1a2b3c4d5",
        "https://login.tailscale.com/a/",
        "https://login.tailscale.com/admin/machines",
        "https://login.tailscale.com/A/l1a2b3c4d5",
        "https://login.tailscale.com/a/../admin",
        "https://login.tailscale.com/a/l1a2b3c4d5/..",
        "https://login.tailscale.com/a/%2e%2e",
        "https://login.tailscale.com/a/l1%41",
        "https://login.tailscale.com/a/x?next=https://example.com",
        "https://login.tailscale.com/a/x#frag",
        "https://login.tailscale.com/a/l1a2b3c4d5.",
        "https://login.tailscale.com/a/l1a2b3c4d5\u{200B}",
        "https://login.tailsc\u{0430}le.com/a/l1a2b3c4d5",
        "https://login.tailscale.com/a/" + String(repeating: "x", count: 129),
        "https://headscale.example.com/register/abc",
    ])
    func rejectsDisguisedPage(address: String) {
        let banner = "# Tailscale SSH requires an additional check.\n# To authenticate, visit: \(address)\n"

        #expect(TailscaleCheck.signIn(inBanner: banner) == .unofficial)
    }

    @Test("超過 4096 bytes 的行不看(與主機一致)")
    func ignoresOverlongLine() {
        let banner = "To authenticate, visit:" + String(repeating: " ", count: 4096) + Self.page

        #expect(TailscaleCheck.signIn(inBanner: banner) == .unofficial)
    }

    @Test("一般的登入橫幅(沒有要求驗證)不是 check mode,即使帶了網址")
    func ignoresOtherBanners() {
        #expect(TailscaleCheck.signIn(inBanner: "Authorized use only.\n") == nil)
        #expect(TailscaleCheck.signIn(inBanner: "Usage policy: https://example.com/policy\n") == nil)
    }

    @Test("不是網頁網址的不算 check mode")
    func ignoresOtherSchemes() {
        #expect(TailscaleCheck.signIn(inBanner: "# To authenticate, visit: javascript:alert(1)\n") == nil)
    }
}
