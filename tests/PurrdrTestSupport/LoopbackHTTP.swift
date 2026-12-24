import Foundation
import PurrdrCore
import PurrdrHTTPS

/// 把送往 `https` 位址的請求以真正的 URLSession 傳輸送到本機的測試伺服器:配對的綁定值只認得 https 位址,測試伺服器只有 http。
public struct LoopbackHTTP: HostServiceHTTPSending {
    private let port: Int
    private let transport: URLSessionHostServiceTransport

    public init(port: Int, timeout: TimeInterval = 15) {
        self.port = port
        transport = URLSessionHostServiceTransport(timeout: timeout)
    }

    private func local(_ url: URL) throws -> URL {
        guard let local = URL(string: "http://127.0.0.1:\(port)\(url.path())") else { throw HostServiceError.unreachable }
        return local
    }

    public func post(_ url: URL, bearerToken: String?, body: Data?) async throws -> HostServiceHTTPResponse {
        try await transport.post(local(url), bearerToken: bearerToken, body: body)
    }

    public func get(_ url: URL, bearerToken: String?) async throws -> HostServiceHTTPResponse {
        try await transport.get(local(url), bearerToken: bearerToken)
    }
}
