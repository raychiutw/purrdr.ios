import Foundation
import Testing

@testable import PurrdrFeatures

/// app 環境(beta／正式,#882、ADR-0026):Info.plist 的值轉成型別、後台網址跟著環境。
@Suite("app 環境")
struct AppEnvironmentTests {
    @Test("環境:只有明確的 beta 才是 beta;沒寫、未取代的變數、其他值一律是正式(預設安全)")
    func environment() {
        #expect(AppEnvironment(infoValue: "beta") == .beta)
        #expect(AppEnvironment(infoValue: "Beta") == .beta)
        #expect(AppEnvironment(infoValue: "production") == .production)
        #expect(AppEnvironment(infoValue: "$(PURRDR_APP_ENVIRONMENT)") == .production)
        #expect(AppEnvironment(infoValue: nil) == .production)
        #expect(AppEnvironment(infoValue: 1) == .production)
    }

    @Test("版本文字:beta build 帶 beta 字樣,正式 build 不變(#910)")
    func versionLabel() {
        #expect(AppEnvironment.beta.versionLabel("0.57.0") == "0.57.0 beta")
        #expect(AppEnvironment.production.versionLabel("0.57.0") == "0.57.0")
    }

    @Test("後台網址:取 Info.plist 的 https 網址;沒寫、未取代、非 https、不是網址一律退回正式網址")
    func backendURL() {
        let stage = "https://backend-stage.example.invalid"
        #expect(AppBackend(environmentValue: "beta", urlValue: stage).baseURL.absoluteString == stage)
        #expect(AppBackend(environmentValue: "beta", urlValue: stage).environment == .beta)
        #expect(AppBackend(environmentValue: "production", urlValue: nil).baseURL == AppBackend.productionURL)
        #expect(AppBackend(environmentValue: "beta", urlValue: "$(PURRDR_BACKEND_URL)").baseURL == AppBackend.productionURL)
        #expect(AppBackend(environmentValue: "beta", urlValue: "http://insecure.example").baseURL == AppBackend.productionURL)
        #expect(AppBackend(environmentValue: "beta", urlValue: "not a url").baseURL == AppBackend.productionURL)
    }

    @Test("推播的後台 endpoint 跟著環境")
    func pushEndpoint() {
        let backend = AppBackend(environmentValue: "beta", urlValue: "https://backend-stage.example.invalid")
        #expect(backend.pushEndpoint.absoluteString == "https://backend-stage.example.invalid/v1/push")
    }

    @Test("正式網址不含 stage")
    func productionURLHasNoStage() {
        #expect(!AppBackend.productionURL.absoluteString.contains("stage"))
    }
}
