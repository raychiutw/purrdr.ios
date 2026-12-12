import Foundation
import PurrdrCore

/// `CloudflareTransport` 的 iOS 實作:以 `URLSession` 呼叫 Cloudflare API 與已部署中繼的 `/version`(#1311)。
/// 不帶 cookie、不留快取;上傳中繼程式比一般請求久,逾時放寬。
public struct URLSessionCloudflareTransport: CloudflareTransport {
    private let session: URLSession

    public init(session: URLSession = URLSessionCloudflareTransport.makeSession()) {
        self.session = session
    }

    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }

    public func send(_ request: CloudflareRequest) async throws -> CloudflareResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        for (field, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: field) }
        let (data, response) = try await session.data(for: urlRequest)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return CloudflareResponse(status: http.statusCode, body: data)
    }
}

/// 打包進 app 的中繼程式(`Resources/relay`,`scripts/sync-purrdr-relay.sh` 同步)。
public enum RelayBundledArtifact {
    /// 資源讀不到或 manifest 壞掉時是 `nil`(畫面說明「這個版本無法部署」)。
    public static func load() -> RelayArtifact? {
        guard let manifestURL = Bundle.module.url(forResource: "manifest", withExtension: "json", subdirectory: "relay"),
              let moduleURL = Bundle.module.url(forResource: "index", withExtension: "js", subdirectory: "relay"),
              let manifestData = try? Data(contentsOf: manifestURL), let module = try? Data(contentsOf: moduleURL) else { return nil }
        return try? RelayArtifact(manifestData: manifestData, module: module)
    }
}
