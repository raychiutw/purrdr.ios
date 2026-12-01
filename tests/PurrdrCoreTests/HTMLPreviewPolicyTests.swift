import Foundation
import Testing
@testable import PurrdrCore

/// #772 / ADR-0021:HTML 預覽只放行四個 CDN 的 https,其餘請求一律擋下。
@Suite("HTML 預覽允許清單")
struct HTMLPreviewPolicyTests {
    private func decision(_ text: String) -> HTMLPreviewPolicy.Decision {
        HTMLPreviewPolicy.decide(URL(string: text)!)
    }

    @Test("四個 CDN 的 https 放行", arguments: [
        "https://cdn.jsdelivr.net/npm/chart.js@4/dist/chart.umd.min.js",
        "https://fastly.jsdelivr.net/npm/x/y.js",
        "https://cdnjs.cloudflare.com/ajax/libs/d3/7.9.0/d3.min.js",
        "https://unpkg.com/react@18/umd/react.production.min.js",
        "https://fonts.googleapis.com/css2?family=Inter",
        "https://fonts.gstatic.com/s/inter/v1/x.woff2",
        "HTTPS://CDN.JSDELIVR.NET/npm/a.js",
        "https://cdn.jsdelivr.net:443/npm/a.js",
    ])
    func allowsAllowlistedHttps(_ text: String) {
        #expect(decision(text) == .allow)
    }

    @Test("http 一律擋,即使是允許清單的網域", arguments: [
        "http://cdn.jsdelivr.net/npm/a.js",
        "http://unpkg.com/a.js",
    ])
    func blocksPlainHttp(_ text: String) {
        #expect(decision(text) == .block(.insecureScheme))
    }

    @Test("子網域偽裝、字尾相同、userinfo 偽裝都擋", arguments: [
        "https://cdn.jsdelivr.net.evil.com/a.js",
        "https://evil-unpkg.com/a.js",
        "https://unpkg.com.evil.io/a.js",
        "https://evil.com/unpkg.com/a.js",
        "https://unpkg.com" + "@evil.com/a.js",
        "https://unpkg.com:pw" + "@unpkg.com/a.js",
        "https://sub.unpkg.com/a.js",
        "https://jsdelivr.net/a.js",
    ])
    func blocksLookalikeHosts(_ text: String) {
        #expect(decision(text) == .block(.hostNotAllowed))
    }

    @Test("IP 位址擋(含 IPv6、十進位與十六進位寫法)", arguments: [
        "https://1.1.1.1/a.js",
        "https://[::1]/a.js",
        "https://3232235777/a.js",
        "https://0x7f000001/a.js",
        "https://127.0.0.1/a.js",
    ])
    func blocksIPAddresses(_ text: String) {
        #expect(decision(text) == .block(.hostNotAllowed))
    }

    @Test("非標準連接埠擋")
    func blocksCustomPort() {
        #expect(decision("https://unpkg.com:8443/a.js") == .block(.hostNotAllowed))
    }

    @Test("data:、blob:、about:blank 是頁面內資源,放行")
    func allowsInlineSchemes() {
        #expect(decision("data:image/png;base64,AAAA") == .allow)
        #expect(decision("blob:https://unpkg.com/1234") == .allow)
        #expect(decision("about:blank") == .allow)
    }

    @Test("其他 scheme 擋", arguments: [
        "file:///etc/passwd",
        "javascript:alert(1)",
        "ftp://unpkg.com/a.js",
        "ws://unpkg.com/a",
        "wss://unpkg.com/a",
        "tel:+886123",
        "mailto:a" + "@b.c",
        "purrdr://open",
        "about:srcdoc",
    ])
    func blocksOtherSchemes(_ text: String) {
        #expect(decision(text) == .block(.schemeNotAllowed))
    }

    @Test("重新導向:目標也要在允許清單,否則擋")
    func redirectTargetsAreChecked() {
        let from = URL(string: "https://cdn.jsdelivr.net/npm/a.js")!
        #expect(HTMLPreviewPolicy.decideRedirect(from: from, to: URL(string: "https://unpkg.com/b.js")!) == .allow)
        #expect(HTMLPreviewPolicy.decideRedirect(from: from, to: URL(string: "https://evil.com/b.js")!) == .block(.hostNotAllowed))
        #expect(HTMLPreviewPolicy.decideRedirect(from: from, to: URL(string: "http://unpkg.com/b.js")!) == .block(.insecureScheme))
        #expect(HTMLPreviewPolicy.decideRedirect(from: from, to: URL(string: "file:///x")!) == .block(.schemeNotAllowed))
    }

    @Test("主框架導覽:只有初次載入(about:blank)可過,點連結跳走一律擋")
    func mainFrameNavigationIsBlockedExceptInitialLoad() {
        #expect(HTMLPreviewPolicy.decideMainFrameNavigation(URL(string: "about:blank")!) == .allow)
        #expect(HTMLPreviewPolicy.decideMainFrameNavigation(URL(string: "https://unpkg.com/")!) == .block(.mainFrameNavigation))
        #expect(HTMLPreviewPolicy.decideMainFrameNavigation(URL(string: "https://evil.com/")!) == .block(.mainFrameNavigation))
        #expect(HTMLPreviewPolicy.decideMainFrameNavigation(URL(string: "data:text/html,hi")!) == .block(.mainFrameNavigation))
    }

    @Test("沒有 host 的 https 網址擋")
    func blocksHostlessHttps() {
        #expect(decision("https:///a.js") == .block(.hostNotAllowed))
    }

    @Test("內容規則 JSON:先擋全部,再逐一放行允許清單與頁面內 scheme;規則與判斷一致")
    func contentRuleListMatchesPolicy() throws {
        let data = try #require(HTMLPreviewPolicy.contentRuleListJSON.data(using: .utf8))
        let rules = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let actions = rules.compactMap { ($0["action"] as? [String: Any])?["type"] as? String }
        #expect(actions.first == "block")
        #expect(actions.dropFirst().allSatisfy { $0 == "ignore-previous-rules" })

        let allowFilters = rules.dropFirst().compactMap { ($0["trigger"] as? [String: Any])?["url-filter"] as? String }
        for host in HTMLPreviewPolicy.allowedHosts {
            let escaped = host.replacingOccurrences(of: ".", with: #"\."#)
            #expect(allowFilters.contains("^https://\(escaped)/"), "缺 \(host)")
        }
        #expect(allowFilters.contains("^data:"))
        #expect(allowFilters.contains("^blob:"))
        #expect(allowFilters.count == HTMLPreviewPolicy.allowedHosts.count + 2)
        #expect(!HTMLPreviewPolicy.allowedHosts.contains { $0.hasPrefix("http:") })
    }

    @Test("允許清單只有四個 CDN 家族")
    func allowlistFamilies() {
        #expect(Set(HTMLPreviewPolicy.allowedHosts) == [
            "cdn.jsdelivr.net", "fastly.jsdelivr.net", "cdnjs.cloudflare.com", "unpkg.com",
            "fonts.googleapis.com", "fonts.gstatic.com",
        ])
    }
}
