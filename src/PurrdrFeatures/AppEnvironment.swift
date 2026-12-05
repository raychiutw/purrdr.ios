import Foundation

/// 這個 build 是 beta 還是正式(#882、ADR-0026)。
///
/// 值來自 build setting `PURRDR_APP_ENVIRONMENT`,經 app 的 Info.plist 鍵 `PurrdrAppEnvironment` 帶進來,
/// 只在 app 入口讀一次。只有明確的 `beta` 才是 beta;沒寫、沒被取代的變數與其他值一律是正式,預設是安全的一邊。
public enum AppEnvironment: Equatable, Sendable {
    case production
    case beta

    public init(infoValue: Any?) {
        if let value = infoValue as? String, value.lowercased() == "beta" {
            self = .beta
        } else {
            self = .production
        }
    }

    /// 設定頁與診斷顯示的版本文字:beta build 帶 `beta` 字樣,測試者一眼分得出(#910);正式 build 不變。
    public func versionLabel(_ version: String) -> String {
        switch self {
        case .beta: "\(version) beta"
        case .production: version
        }
    }
}

/// 這個 build 連哪個後台。
///
/// 網址來自 build setting `PURRDR_BACKEND_URL`(Info.plist `PurrdrBackendURL`):stage 網址只出現在 beta 建置的設定,
/// 不寫進原始碼,所以正式 build 的執行檔與 Info.plist 不含 stage 網址(archive 後由 `scripts/scan-archive-for-stage.sh` 檢查)。
/// 沒寫、沒被取代、不是 https 網址一律退回正式網址。
public struct AppBackend: Equatable, Sendable {
    /// 正式後台的 Worker 網址。
    public static let productionURL = URL(string: "https://purrdr-backend.lean-lean.workers.dev")!

    public let environment: AppEnvironment
    public let baseURL: URL

    public init(environmentValue: Any?, urlValue: Any?) {
        environment = AppEnvironment(infoValue: environmentValue)
        if let text = urlValue as? String, let url = URL(string: text), url.scheme?.lowercased() == "https", url.host() != nil {
            baseURL = url
        } else {
            baseURL = Self.productionURL
        }
    }

    /// 主機外掛呼叫的後台網址,寫進主機上的配對檔(`push.install` 傳的 endpoint)。
    public var pushEndpoint: URL { baseURL.appending(path: "v1/push") }
}
