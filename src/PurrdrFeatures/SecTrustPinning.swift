import Foundation
import PurrdrCore
import PurrdrHTTPS
import Security
import Synchronization

/// 握手中的 `SecTrust`:取葉憑證再比對釘住的指紋(purrdr.host ADR-0036)。
enum SecTrustPin {
    static func decision(pin: TLSKeyFingerprint?, trust: SecTrust) -> TLSPinPolicy.Decision {
        guard pin != nil else { return .useSystemTrust }
        let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
        return TLSPinPolicy.decision(pin: pin, leafCertificateDER: leaf.map { SecCertificateCopyData($0) as Data })
    }
}

/// 以公鑰指紋取代系統信任評估的 URLSession delegate;不符一律取消握手並記下。同時拒絕重新導向(#574)。
final class SecTrustPinningDelegate: NSObject, URLSessionTaskDelegate, TLSPinRejectionReporting, Sendable {
    private let pin: TLSKeyFingerprint
    private let rejected = Mutex(false)

    init(pin: TLSKeyFingerprint) {
        self.pin = pin
    }

    /// 最近一次握手是不是因為指紋不符被擋下;之後相符的握手會清掉。
    var didReject: Bool { rejected.withLock { $0 } }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        evaluate(challenge, completionHandler)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        evaluate(challenge, completionHandler)
    }

    private func evaluate(
        _ challenge: URLAuthenticationChallenge,
        _ completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        switch SecTrustPin.decision(pin: pin, trust: trust) {
        case .accept:
            rejected.withLock { $0 = false }
            completionHandler(.useCredential, URLCredential(trust: trust))
        case .reject, .useSystemTrust:
            rejected.withLock { $0 = true }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

/// 依指紋各配一個 session 與 delegate,重複連線共用。
public final class SystemTLSPinnedSessions: TLSPinnedSessionProviding {
    public static let shared = SystemTLSPinnedSessions()

    private let sessions = Mutex<[TLSKeyFingerprint: (URLSession, SecTrustPinningDelegate)]>([:])

    public init() {}

    public func session(for pin: TLSKeyFingerprint) -> (URLSession, any TLSPinRejectionReporting)? {
        sessions.withLock { table -> (URLSession, any TLSPinRejectionReporting) in
            if let existing = table[pin] { return (existing.0, existing.1) }
            let delegate = SecTrustPinningDelegate(pin: pin)
            let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
            table[pin] = (session, delegate)
            return (session, delegate)
        }
    }
}

/// 手動配對前探測主機出示的憑證(purrdr.ios#1569):只握手,系統信任就回 `trusted`,不信任就回它出示的公鑰指紋;不送任何請求。
public struct SystemTLSPresentationProbe: TLSPresentationProbing {
    public init() {}

    public func presentedTLS(of url: URL) async -> TLSPresentation {
        let delegate = TLSPresentationProbeDelegate()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        _ = try? await session.data(for: request)
        return delegate.outcome ?? .unreachable
    }
}

/// 握手中先看系統信不信任這張憑證,記下結果後一律取消(不讓請求送出去)。
private final class TLSPresentationProbeDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private let recorded = Mutex<TLSPresentation?>(nil)

    var outcome: TLSPresentation? { recorded.withLock { $0 } }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        evaluate(challenge, completionHandler)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        evaluate(challenge, completionHandler)
    }

    private func evaluate(
        _ challenge: URLAuthenticationChallenge,
        _ completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        // 主機名稱也要對得上才算系統信任:SecTrust 預設就帶 SSL 政策與連線的主機名稱。
        if SecTrustEvaluateWithError(trust, nil) {
            recorded.withLock { $0 = .trusted }
        } else {
            let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
            let fingerprint = leaf.flatMap { TLSPinPolicy.fingerprint(ofCertificate: SecCertificateCopyData($0) as Data) }
            recorded.withLock { $0 = fingerprint.map(TLSPresentation.untrusted) ?? .unreachable }
        }
        completionHandler(.cancelAuthenticationChallenge, nil)
    }
}
