import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization

/// 扮演主機服務的 HTTPS 配對規則(purrdr.host 的 `fixtures/https-pairing-code/`):收下承諾、給主機亂數、核對揭露、算出要在主機終端機輸入的驗證碼。
/// 一個實例是一次配對。
public final class PairingHostSide: Sendable {
    /// 主機另外給的驗證碼:新規則下 app 一律不看,畫面上不該出現。
    public static let hostSentCode = "482913"
    public static let hostNonce = PairingNonce(bytes: Data((0..<32).map { UInt8(0xc0 + $0) }))!

    private struct State {
        var binding: Data?
        var commitment: String?
        var deviceNonce: PairingNonce?
        var reveals = 0
    }

    private let publicAddress: String?
    private let tlsPin: TLSKeyFingerprint?
    private let hostNonce: PairingNonce
    private let state = Mutex(State())

    /// `publicAddress` 沒給時用請求送到的位址;`tlsPin` 是主機自己的 TLS 公鑰指紋,用公共 CA 時是 `nil`。
    public init(publicAddress: String? = nil, tlsPin: TLSKeyFingerprint? = nil, hostNonce: PairingNonce = PairingHostSide.hostNonce) {
        self.publicAddress = publicAddress
        self.tlsPin = tlsPin
        self.hostNonce = hostNonce
    }

    /// 主機算出的驗證碼;還沒收到對得上承諾的亂數時是 `nil`。
    public var verificationCode: String? {
        state.withLock { state in
            guard let binding = state.binding, let deviceNonce = state.deviceNonce else { return nil }
            return HTTPSPairingCode.verificationCode(binding: binding, deviceNonce: deviceNonce, hostNonce: hostNonce)
        }
    }

    public var commitment: String? { state.withLock { $0.commitment } }
    public var reveals: Int { state.withLock { $0.reveals } }

    /// `POST /v1/pair`:記下承諾。回待核准要帶的主機亂數。
    @discardableResult
    public func begin(url: URL, body: Data?, tlsPin requestPin: TLSKeyFingerprint? = nil) -> String {
        let commitment = Self.object(body)["commitment"] as? String
        let origin = publicAddress ?? "https://\(url.host() ?? ""):\(url.port ?? 443)"
        state.withLock {
            $0 = State(binding: HTTPSPairingCode.binding(address: origin, tlsPin: tlsPin ?? requestPin), commitment: commitment)
        }
        return hostNonce.hex
    }

    /// `POST /v1/pair/reveal`:亂數與承諾對得上才收下。
    @discardableResult
    public func reveal(body: Data?) -> Bool {
        let nonce = (Self.object(body)["device_nonce"] as? String).flatMap(PairingNonce.init(hex:))
        return state.withLock { state in
            state.reveals += 1
            guard let nonce, let binding = state.binding,
                  HTTPSPairingCode.commitment(binding: binding, deviceNonce: nonce).map({ String(format: "%02x", $0) }).joined() == state.commitment
            else { return false }
            state.deviceNonce = nonce
            return true
        }
    }

    private static func object(_ body: Data?) -> [String: Any] {
        body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    public static func json(_ object: [String: Any], status: Int = 200) -> HostServiceHTTPResponse {
        HostServiceHTTPResponse(status: status, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }

    /// 待核准的內容;驗證碼那一欄是 `hostSentCode`。
    public static func pending(hostNonce: String? = nil, approvalID: String? = nil) -> [String: Any] {
        var object: [String: Any] = ["status": "pending", "verification_code": hostSentCode, "expires_at": "2026-12-06T10:10:00Z"]
        if let hostNonce { object["host_nonce"] = hostNonce }
        if let approvalID { object["approval_id"] = approvalID }
        return object
    }

    /// 一般情況的三個配對入口:配對待核准、揭露、第一次查狀態就核准。不是配對的路徑回 `nil`。
    public func respond(to url: URL, body: Data?, tlsPin: TLSKeyFingerprint? = nil, deviceToken: String, readOnly: Bool = false) -> HostServiceHTTPResponse? {
        switch url.path() {
        case "/v1/pair":
            let nonce = begin(url: url, body: body, tlsPin: tlsPin)
            return Self.json(["device_id": "d1", "device_token": deviceToken, "read_only": readOnly, "approval": Self.pending(hostNonce: nonce)])
        case "/v1/pair/reveal":
            guard reveal(body: body) else {
                return Self.json(["type": "error", "code": "invalid_message", "message": "commitment"], status: 400)
            }
            return Self.json(Self.pending())
        case "/v1/pair/status":
            return Self.json(["status": "approved"])
        default:
            return nil
        }
    }
}

extension HostServicePairing {
    /// 時間不前進的配對:期限一直不到,重送的間隔立刻過去。
    public static func untimed(http: any HostServiceHTTPSending) -> HostServicePairing {
        let start = ContinuousClock.now
        return HostServicePairing(
            http: http,
            sleep: { duration in
                if duration < .seconds(4) { return try Task.checkCancellation() }
                try await suspendUntilCancelled()
            },
            now: { start })
    }
}
