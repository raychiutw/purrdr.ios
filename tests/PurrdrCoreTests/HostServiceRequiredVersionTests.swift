import PurrdrCore
import PurrdrNotificationContent
import Testing

/// app 要求的主機服務最低版本(ADR-0018、#779):單一門檻,取代逐項功能的版本門檻。
@Suite("主機服務要求的最低版本")
struct HostServiceRequiredVersionTests {
    @Test("最低版本是 0.19.0(目前最新功能的門檻)")
    func minimumIsNewestFeatureVersion() {
        #expect(HostServiceRequirement.minimumVersion == HostServiceVersion(0, 19, 0))
    }

    @Test("剛好等於最低版本可用", arguments: ["0.19.0", "0.19.0-beta.1"])
    func exactMinimumIsSatisfied(_ installed: String) {
        #expect(HostServiceRequirement.isSatisfied(by: installed))
    }

    @Test("主機較新仍可用(主機先更新、app 還沒更新)", arguments: ["0.19.1", "0.20.0", "0.99.9", "1.0.0", "2.3.4"])
    func newerHostStaysUsable(_ installed: String) {
        #expect(HostServiceRequirement.isSatisfied(by: installed))
    }

    @Test("比最低版本舊、沒回報或看不懂的版本不可用", arguments: ["0.18.9", "0.12.0", "0.4.0", "0.0.0", "", "garbage", "v0.19.0", "1.2.3.4"])
    func olderOrUnreadableIsNotSatisfied(_ installed: String) {
        #expect(!HostServiceRequirement.isSatisfied(by: installed))
    }

    @Test("沒回報版本不可用")
    func missingVersionIsNotSatisfied() {
        #expect(!HostServiceRequirement.isSatisfied(by: nil))
    }

    @Test("必要能力:握手回報的 features 要有 conversation_channel,版本夠新也一樣")
    func requiresConversationChannelCapability() {
        #expect(HostServiceRequirement.requiredCapabilities.contains("conversation_channel"))
        #expect(HostServiceRequirement.isSatisfied(by: "0.19.0", features: ["herdr_theme", "conversation_channel"]))
        #expect(!HostServiceRequirement.isSatisfied(by: "0.19.0", features: ["herdr_theme"]))
        #expect(!HostServiceRequirement.isSatisfied(by: "9.0.0", features: []))
    }

    @Test("沒回報 features 不算有能力;版本不夠也不可用")
    func missingFeaturesOrOldVersionIsNotSatisfied() {
        #expect(!HostServiceRequirement.isSatisfied(by: "0.19.0", features: nil))
        #expect(!HostServiceRequirement.isSatisfied(by: "0.18.0", features: ["conversation_channel"]))
        #expect(!HostServiceRequirement.isSatisfied(by: nil, features: ["conversation_channel"]))
    }

    @Test("缺能力只在握手明確回報了 features 且沒有必要能力時成立(沒回報是未知,不先擋)")
    func lacksCapabilityOnlyWhenFeaturesAreReported() {
        #expect(HostServiceRequirement.lacksRequiredCapability(features: ["herdr_theme"]))
        #expect(HostServiceRequirement.lacksRequiredCapability(features: []))
        #expect(!HostServiceRequirement.lacksRequiredCapability(features: ["conversation_channel"]))
        #expect(!HostServiceRequirement.lacksRequiredCapability(features: nil))
    }

    // MARK: Beta App 的最低版本(ADR-0035:Beta 連 beta 頻道的主機服務,門檻比正式版高;正式版的 0.19.0 不動)

    @Test("正式 App 的最低版本仍是 0.19.0,Beta App 是 0.26.0(中繼改用房間金鑰,purrdr.host#329)")
    func minimumDependsOnTheApp() {
        #expect(HostServiceRequirement.minimumVersion(for: AppIdentity(bundleID: AppIdentity.productionBundleID)) == HostServiceVersion(0, 19, 0))
        #expect(HostServiceRequirement.minimumVersion(for: AppIdentity(bundleID: AppIdentity.betaBundleID)) == HostServiceVersion(0, 26, 0))
        // extension 換算成它所屬的主 App
        #expect(HostServiceRequirement.minimumVersion(for: AppIdentity(bundleID: "com.raychiu.purrdr.beta.notification-service")) == HostServiceVersion(0, 26, 0))
    }

    @Test("Beta App:0.26.0 起(含預發行標記)可用", arguments: ["0.26.0", "0.26.0-beta.1", "0.26.1", "0.27.0", "1.0.0"])
    func betaAcceptsFromTheBetaMinimum(_ installed: String) {
        #expect(HostServiceRequirement.isSatisfied(by: installed, for: AppIdentity(bundleID: AppIdentity.betaBundleID)))
    }

    @Test("Beta App:沒有房間金鑰中繼的 0.25.x 與更舊的不可用", arguments: ["0.25.0", "0.25.0-beta.79", "0.25.9", "0.24.0", "0.19.0", "0.4.0"])
    func betaRejectsOlderThanTheBetaMinimum(_ installed: String) {
        #expect(!HostServiceRequirement.isSatisfied(by: installed, for: AppIdentity(bundleID: AppIdentity.betaBundleID)))
    }

    @Test("正式 App:0.24.0 仍可用(Beta 的門檻不外溢)")
    func productionStillAcceptsTheStableRelease() {
        #expect(HostServiceRequirement.isSatisfied(by: "0.24.0", for: AppIdentity(bundleID: AppIdentity.productionBundleID)))
    }

    @Test("Beta App 含必要能力的判斷也用 Beta 的門檻")
    func betaCapabilityCheckUsesTheBetaMinimum() {
        let beta = AppIdentity(bundleID: AppIdentity.betaBundleID)
        #expect(HostServiceRequirement.isSatisfied(by: "0.26.0-beta.1", features: ["conversation_channel"], for: beta))
        #expect(!HostServiceRequirement.isSatisfied(by: "0.25.0", features: ["conversation_channel"], for: beta))
    }
}
