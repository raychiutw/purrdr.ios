import Foundation
import PurrdrCore
import PurrdrFeatures

/// Purrdr 後台與 Google 登入的設定。
///
/// 後台設定見 raychiutw/purrdr.server 的 README.md「上線前要填的東西」。
enum BackendConfiguration {
    /// 這個 build 的後台(#882、ADR-0026):由 build setting `PURRDR_APP_ENVIRONMENT`／`PURRDR_BACKEND_URL` 決定。
    /// 正式 build 是 production,beta build 連 stage。
    static let backend = AppBackend(
        environmentValue: Bundle.main.object(forInfoDictionaryKey: "PurrdrAppEnvironment"),
        urlValue: Bundle.main.object(forInfoDictionaryKey: "PurrdrBackendURL"))

    /// 後台的 Worker 網址。
    static var baseURL: URL { backend.baseURL }

    /// Google Cloud Console 的 iOS OAuth client ID(與後台 `GOOGLE_CLIENT_IDS` 相同)。
    static let googleClientID = "1026000701769-rvh7oog9r0f8svhrf2bvpbqp0vcfskft.apps.googleusercontent.com"
}

/// 推播(#29)。
enum PushSettings {
    /// 主機外掛在公開 repo raychiutw/purrdr.host 的 `host-plugin/`(`herdr plugin install` 的來源，herdr 0.9.5 接受 `OWNER/REPO/SUBDIR`)。
    static let pluginSource = "raychiutw/purrdr.host/host-plugin"

    /// 主機外掛呼叫的後台網址，寫進主機上的配對檔。
    static var endpoint: URL { BackendConfiguration.backend.pushEndpoint }

    /// APNs 環境:Xcode 直接安裝的 Debug build 拿到的是 sandbox token,TestFlight／App Store 是 production。
    static var environment: MemberSession.PushEnvironment {
        #if DEBUG
        .sandbox
        #else
        .production
        #endif
    }
}
