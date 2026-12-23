import Foundation
import PurrdrCore
import PurrdrHTTPS
import Testing

/// 手動配對看主機出示的 TLS 憑證(purrdr.ios#1569):探測結果經配對元件交給流程。
@Suite("TLS 出示的憑證探測")
struct TLSPresentationTests {
    static let presented = TLSKeyFingerprint(base64URL: "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY")!

    private struct Probing: HostServiceHTTPSending {
        var presentation: TLSPresentation
        func presentedTLS(of url: URL) async -> TLSPresentation { presentation }
        func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse { throw HostServiceError.unexpectedResponse }
        func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse { throw HostServiceError.unexpectedResponse }
    }

    private struct Plain: HostServiceHTTPSending {
        func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse { throw HostServiceError.unexpectedResponse }
        func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse { throw HostServiceError.unexpectedResponse }
    }

    @Test("不被系統信任的憑證:回報主機出示的指紋")
    func reportsUntrustedFingerprint() async {
        let pairing = HostServicePairing(http: Probing(presentation: .untrusted(Self.presented)))

        let result = await pairing.presentedTLS(of: HostServiceAddress("https://203.0.113.5:47821")!)

        #expect(result == .untrusted(Self.presented))
    }

    @Test("位址已有指紋或是本機測試用的 http:不探測,視為不必確認")
    func skipsPinnedAndPlainHTTPAddresses() async {
        let pairing = HostServicePairing(http: Probing(presentation: .untrusted(Self.presented)))
        var pinned = HostServiceAddress("https://203.0.113.5:47821")!
        pinned.tlsPin = Self.presented

        #expect(await pairing.presentedTLS(of: pinned) == .trusted)
        #expect(await pairing.presentedTLS(of: HostServiceAddress("http://127.0.0.1:47820")!) == .trusted)
    }

    @Test("不會探測的傳送器(測試替身):預設視為可信,維持原本的行為")
    func defaultIsTrusted() async {
        let result = await HostServicePairing(http: Plain()).presentedTLS(of: HostServiceAddress("https://203.0.113.5:47821")!)

        #expect(result == .trusted)
    }
}
