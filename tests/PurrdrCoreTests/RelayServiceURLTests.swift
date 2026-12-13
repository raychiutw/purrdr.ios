import PurrdrCore
import Testing

/// 中繼服務網址(purrdr.host#ADR-0032):`https://<網域>[:<埠>]`,不帶路徑、query、fragment、帳密與空白。
@Suite("中繼服務網址:格式與 https／wss 轉換")
struct RelayServiceURLTests {
    @Test("合規的 https 網址(含埠)")
    func acceptsHTTPS() {
        #expect(RelayServiceURL.validatedHTTPS("https://purrdr-relay.a.workers.dev")?.absoluteString == "https://purrdr-relay.a.workers.dev")
        #expect(RelayServiceURL.validatedHTTPS("https://relay.example.test:8443")?.port == 8443)
    }

    @Test("不合規:http、路徑、尾端斜線、query、fragment、帳密、空白、非 ASCII、超過 2048 bytes", arguments: [
        "http://a.example", "wss://a.example", "https://a.example/", "https://a.example/v1", "https://a.example?x", "https://a.example#f",
        "https://u:p@example.com", "https://a .example", "https://相機.example", "https://", "",
        "https://" + String(repeating: "a", count: 2048) + ".example",
    ])
    func rejects(text: String) {
        #expect(RelayServiceURL.validatedHTTPS(text) == nil)
    }

    @Test("https 換成 wss;wss 換成 https")
    func conversions() {
        #expect(RelayServiceURL.webSocketURL(fromHTTPS: "https://a.example:8443")?.absoluteString == "wss://a.example:8443")
        #expect(RelayServiceURL.httpsText(fromWebSocket: "wss://purrdr-relay.a.workers.dev") == "https://purrdr-relay.a.workers.dev")
        #expect(RelayServiceURL.httpsText(fromWebSocket: "wss://a.example/x") == nil)
        #expect(RelayServiceURL.httpsText(fromWebSocket: "https://a.example") == nil)
    }

    @Test("兩種寫法視為同一個中繼服務")
    func sameService() {
        #expect(RelayServiceURL.isSameService("wss://a.example", "https://a.example"))
        #expect(RelayServiceURL.isSameService("https://A.example", "wss://a.example"))
        #expect(!RelayServiceURL.isSameService("wss://a.example", "https://b.example"))
        #expect(!RelayServiceURL.isSameService("wss://a.example", nil))
    }

    @Test("不分寫法取 https 文字:https 與 wss 都收,其餘不合規是 nil;保留原本大小寫")
    func httpsTextFromEitherScheme() {
        #expect(RelayServiceURL.httpsText(from: "https://A.example") == "https://A.example")
        #expect(RelayServiceURL.httpsText(from: "wss://a.example:8443") == "https://a.example:8443")
        #expect(RelayServiceURL.httpsText(from: "http://a.example") == nil)
        #expect(RelayServiceURL.httpsText(from: "wss://a.example/x") == nil)
        #expect(RelayServiceURL.httpsText(from: nil) == nil)
    }

    @Test("明確的格式驗證:https 或 wss 合規才算")
    func isValid() {
        #expect(RelayServiceURL.isValid("wss://a.example"))
        #expect(RelayServiceURL.isValid("https://a.example"))
        #expect(!RelayServiceURL.isValid("a.example"))
        #expect(!RelayServiceURL.isValid(nil))
    }

    @Test("由 workers.dev 主機名組出中繼服務清單的 wss 寫法")
    func webSocketTextFromHost() {
        #expect(RelayServiceURL.webSocketText(host: "purrdr-relay.a.workers.dev") == "wss://purrdr-relay.a.workers.dev")
    }
}
