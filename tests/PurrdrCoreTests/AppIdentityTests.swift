import Foundation
import PurrdrNotificationContent
import Testing

/// App 識別(ADR-0035、#1320):所有由 bundle id 衍生的字串集中在 `AppIdentity`。
/// 正式 App 的衍生值必須和重構前寫死的字面值逐一相同(舊使用者的 Keychain 與 App Group 資料不得失效)。
@Suite("App 識別")
struct AppIdentityTests {
    static let production = AppIdentity(bundleID: "com.raychiu.purrdr")
    static let beta = AppIdentity(bundleID: "com.raychiu.purrdr.beta")

    @Test("正式 App:衍生值與重構前寫死的字面值逐一相同", arguments: [
        ("keychain 預設服務名(權杖)", production.keychainService(), "com.raychiu.purrdr"),
        ("keychain 主機設定", production.keychainService("host"), "com.raychiu.purrdr.host"),
        ("keychain 主機密碼", production.keychainService("host-secret"), "com.raychiu.purrdr.host-secret"),
        ("keychain 裝置金鑰", production.keychainService("device-key"), "com.raychiu.purrdr.device-key"),
        ("keychain 裝置權杖", production.keychainService("device-token"), "com.raychiu.purrdr.device-token"),
        ("keychain 待撤銷推播", production.keychainService("push-revocations"), "com.raychiu.purrdr.push-revocations"),
        ("keychain 重裝標記", production.keychainService("install-marker"), "com.raychiu.purrdr.install-marker"),
        ("App Group", production.appGroup, "group.com.raychiu.purrdr"),
        ("URL scheme", production.urlScheme, "purrdr"),
        ("log subsystem", production.logSubsystem, "com.raychiu.purrdr"),
        ("佇列標籤 mermaid", production.queueLabel("mermaid"), "com.raychiu.purrdr.mermaid"),
        ("佇列標籤 hitch-log", production.queueLabel("hitch-log"), "com.raychiu.purrdr.hitch-log"),
        ("佇列標籤 network-path", production.queueLabel("network-path"), "com.raychiu.purrdr.network-path"),
        ("佇列標籤 traffic-network", production.queueLabel("traffic-network"), "com.raychiu.purrdr.traffic-network"),
    ] as [(String, String, String)])
    func productionValuesUnchanged(_ name: String, _ actual: String, _ expected: String) {
        #expect(actual == expected, "\(name)")
    }

    @Test("正式 App:重裝時要清掉的 Keychain 服務名清單與重構前相同")
    func productionPurgeServices() {
        #expect(Self.production.purgeKeychainServices == [
            "com.raychiu.purrdr.host", "com.raychiu.purrdr.host-secret", "com.raychiu.purrdr.device-key",
            "com.raychiu.purrdr.device-token", "com.raychiu.purrdr", "purrdr.offlineQueue",
        ])
    }

    @Test("Beta App:Keychain、App Group、URL scheme、log subsystem 都帶 beta", arguments: [
        ("keychain 預設服務名", beta.keychainService(), "com.raychiu.purrdr.beta"),
        ("keychain 主機設定", beta.keychainService("host"), "com.raychiu.purrdr.beta.host"),
        ("keychain 裝置權杖", beta.keychainService("device-token"), "com.raychiu.purrdr.beta.device-token"),
        ("App Group", beta.appGroup, "group.com.raychiu.purrdr.beta"),
        ("URL scheme", beta.urlScheme, "purrdr-beta"),
        ("log subsystem", beta.logSubsystem, "com.raychiu.purrdr.beta"),
        ("佇列標籤", beta.queueLabel("mermaid"), "com.raychiu.purrdr.beta.mermaid"),
    ] as [(String, String, String)])
    func betaValuesAreDistinct(_ name: String, _ actual: String, _ expected: String) {
        #expect(actual == expected, "\(name)")
        #expect(Self.production.keychainService() != Self.beta.keychainService())
    }

    @Test("擴充(通知服務、小工具)的 bundle id 與主 App 算出同一組識別", arguments: [
        ("com.raychiu.purrdr.notification-service", "com.raychiu.purrdr"),
        ("com.raychiu.purrdr.widgets", "com.raychiu.purrdr"),
        ("com.raychiu.purrdr.beta.notification-service", "com.raychiu.purrdr.beta"),
        ("com.raychiu.purrdr.beta.widgets", "com.raychiu.purrdr.beta"),
        ("com.raychiu.purrdr", "com.raychiu.purrdr"),
        ("com.raychiu.purrdr.beta", "com.raychiu.purrdr.beta"),
    ])
    func extensionsNormalizeToApp(_ bundleID: String, _ app: String) {
        #expect(AppIdentity(bundleID: bundleID).appBundleID == app)
    }

    @Test("認不得的 bundle id(測試宿主、沒有 bundle id)一律當正式 App", arguments: ["com.apple.dt.xctest.tool", "", "com.example.other"])
    func unknownFallsBackToProduction(_ bundleID: String) {
        #expect(AppIdentity(bundleID: bundleID) == Self.production)
        #expect(AppIdentity(bundleID: nil) == Self.production)
    }

    @Test("接受的連結 scheme:正式只有 purrdr;Beta 認自己的,也認主機端還沒改的 purrdr")
    func acceptedSchemes() {
        #expect(Self.production.acceptedLinkSchemes == ["purrdr"])
        #expect(Self.beta.acceptedLinkSchemes == ["purrdr-beta", "purrdr"])
    }
}
