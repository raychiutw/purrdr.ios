import Foundation

/// 對 Cloudflare API 送出的 HTTP 方法。
public enum CloudflareMethod: String, Sendable, CustomStringConvertible {
    case get = "GET"
    case put = "PUT"
    case post = "POST"
    case delete = "DELETE"

    public var description: String { rawValue }
}

/// 對 Cloudflare API(與已部署中繼的 `/version`)送請求的介面。可攜核心不直接用 `URLSession`:
/// iOS 的實作是 `PurrdrFeatures.URLSessionCloudflareTransport`,測試換成假的。
public protocol CloudflareTransport: Sendable {
    func send(_ request: CloudflareRequest) async throws -> CloudflareResponse
}

public struct CloudflareRequest: Sendable, Equatable {
    public var method: CloudflareMethod
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(method: CloudflareMethod, url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

public struct CloudflareResponse: Sendable, Equatable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// `GET /user/tokens/verify` 回的權杖狀態。
public enum CloudflareTokenStatus: Sendable, Equatable, Decodable {
    case active
    /// 過期、停用等其他狀態(保留 Cloudflare 的原字串)。
    case other(String)

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = raw == "active" ? .active : .other(raw)
    }
}

/// `GET /user/tokens/verify` 的結果。
public struct CloudflareVerifiedToken: Decodable, Sendable, Equatable {
    public var id: String
    public var status: CloudflareTokenStatus
    public var expiresOn: String?

    /// 沒設到期日(不會過期)是 `nil`。
    public var expiresAt: Date? { expiresOn.flatMap(CloudflareDate.parse) }

    private enum CodingKeys: String, CodingKey {
        case id, status
        case expiresOn = "expires_on"
    }
}

/// 呼叫 Cloudflare API 的共用層:網址、Bearer 權杖、回應 envelope 與錯誤對應(401、403、其他)只在這裡。
public struct CloudflareClient: Sendable {
    public static let apiBase = "https://api.cloudflare.com/client/v4"

    private let transport: any CloudflareTransport

    public init(transport: any CloudflareTransport) {
        self.transport = transport
    }

    /// 送請求;連不上丟 `unreachable`,取消照常往外丟。
    func send(_ request: CloudflareRequest) async throws -> CloudflareResponse {
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RelayDeploymentError.unreachable
        }
    }

    /// 呼叫一個回 `{ success, errors, result }` envelope 的 API,取出 `result`;401 是權杖無效、403 是權限不足。
    func call<Result: Decodable & Sendable>(
        token: String, _ method: CloudflareMethod, _ url: String, json: String? = nil, body: Data? = nil, contentType: String? = nil
    ) async throws -> Result {
        guard let url = URL(string: url) else { throw RelayDeploymentError.invalidResponse }
        var headers = ["Authorization": "Bearer \(token)"]
        if let contentType { headers["Content-Type"] = contentType } else if json != nil { headers["Content-Type"] = "application/json" }
        let response = try await send(CloudflareRequest(method: method, url: url, headers: headers, body: body ?? json.map { Data($0.utf8) }))
        let envelope = try? JSONDecoder().decode(Envelope<Result>.self, from: response.body)
        guard (200..<300).contains(response.status), envelope?.success != false else {
            if response.status == 401 { throw RelayDeploymentError.tokenRejected }
            if response.status == 403 { throw RelayDeploymentError.insufficientPermission }
            let first = envelope?.errors?.first
            throw RelayDeploymentError.cloudflare(status: response.status, code: first?.code, message: first?.message ?? "")
        }
        guard let result = envelope?.result else {
            if Result.self == Ignored.self { return Ignored() as! Result }
            throw RelayDeploymentError.invalidResponse
        }
        return result
    }

    /// 查權杖狀態與到期日。
    func verifyToken(_ token: String) async throws -> CloudflareVerifiedToken {
        try await call(token: token, .get, "\(Self.apiBase)/user/tokens/verify")
    }

    /// 不看內容的成功回應。
    struct Ignored: Decodable, Sendable {
        init() {}
        init(from decoder: any Decoder) throws {}
    }

    private struct Envelope<Result: Decodable>: Decodable {
        var success: Bool?
        var errors: [CloudflareError]?
        var result: Result?
    }

    private struct CloudflareError: Decodable {
        var code: Int?
        var message: String?
    }
}

/// Cloudflare 回的 ISO 8601 時間(有無小數秒都收)。
enum CloudflareDate {
    static func parse(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: text) ?? fractional.date(from: text)
    }
}
