import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import PurrdrCore
import Synchronization
#if canImport(Security)
import Security
#endif

/// 主機服務自己的 TLS 監聽(purrdr.host ADR-0036):以配對時釘住的公鑰指紋取代系統信任評估。
/// 指紋不符一律取消握手並記下,呼叫端據此回報「TLS 金鑰已更換」;同時拒絕重新導向(#574,與 `RedirectRefusingDelegate` 相同)。
final class TLSPinningDelegate: NSObject, URLSessionTaskDelegate, Sendable {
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

    #if canImport(Security)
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
        switch TLSPinPolicy.decision(pin: pin, trust: trust) {
        case .accept:
            rejected.withLock { $0 = false }
            completionHandler(.useCredential, URLCredential(trust: trust))
        case .reject, .useSystemTrust:
            rejected.withLock { $0 = true }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
    #endif
}
