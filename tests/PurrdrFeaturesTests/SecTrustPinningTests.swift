import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrHTTPS
import Security
import Testing

/// 握手中的 `SecTrust` 對照釘住的指紋(purrdr.ios#1568);測試憑證是 openssl 產生的自簽 P-256 憑證,系統不信任它。
@Suite("SecTrust 指紋釘選")
struct SecTrustPinningTests {
    static let certificateDER = Data(
        base64Encoded: "MIIBmTCCAT6gAwIBAgIUUSs4cVtpA92fTmzXFmAc5YcS7VswCgYIKoZIzj0EAwIwGTEXMBUGA1UEAwwOaG9zdC1hLmV4YW1wbGUwHhcNMjYxMjIxMTMwMDIwWhcNMzYxMjE4MTMwMDIwWjAZMRcwFQYDVQQDDA5ob3N0LWEuZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABIlWwl0r0cWhaKlidJavyGCX65z+oUO+8IBorI5yNyd1SWtduggq8OG9bJpv89gR8nL6zljkuXwk2FtXcyIAgbyjZDBiMB0GA1UdDgQWBBTmKk7q4fE7QL9btNj1hzWfvDNqaTAfBgNVHSMEGDAWgBTmKk7q4fE7QL9btNj1hzWfvDNqaTAPBgNVHRMBAf8EBTADAQH/MA8GA1UdEQQIMAaHBMsAcQUwCgYIKoZIzj0EAwIDSQAwRgIhAP4/bLju+AKOhPxtYfkSz6lYT/u5jqIsehJ2MDM2E1o6AiEA8pLU14a0FjLfGDQSrBvzOSzQ472CA0n/Xthu3fgbmKY=")!
    static let pinMatching = TLSKeyFingerprint(base64URL: "TC0lO3VeJ4_Z_JTS2sJGzJW2AjeELddnXInLIbedaTY")!
    static let pinOther = TLSKeyFingerprint(base64URL: "iBz-Wc0hhd1vKEeNbaGrTW-8j8HS2iMWAN5wAXFshvU")!

    @Test("相符通過、不符擋下、無指紋交給系統(自簽憑證系統不信任)")
    func decisionFromServerTrust() throws {
        let certificate = try #require(SecCertificateCreateWithData(nil, Self.certificateDER as CFData))
        var trust: SecTrust?
        #expect(SecTrustCreateWithCertificates(certificate, SecPolicyCreateBasicX509(), &trust) == errSecSuccess)
        let serverTrust = try #require(trust)

        #expect(SecTrustPin.decision(pin: Self.pinMatching, trust: serverTrust) == .accept)
        #expect(SecTrustPin.decision(pin: Self.pinOther, trust: serverTrust) == .reject)
        #expect(SecTrustPin.decision(pin: nil, trust: serverTrust) == .useSystemTrust)
        #expect(!SecTrustEvaluateWithError(serverTrust, nil))
    }
}
