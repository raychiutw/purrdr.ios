import PurrdrCore
import Testing

/// app 要求的主機服務最低版本(ADR-0018、#779):單一門檻,取代逐項功能的版本門檻。
@Suite("主機服務要求的最低版本")
struct HostServiceRequiredVersionTests {
    @Test("最低版本是 0.29.1(正式與 Beta 相同,2026-12-22 決定)")
    func minimumIsNewestFeatureVersion() {
        #expect(HostServiceRequirement.minimumVersion == HostServiceVersion(0, 29, 1))
    }

    @Test("剛好等於最低版本可用", arguments: ["0.29.1", "0.29.1-beta.1", "0.29.1-beta.88"])
    func exactMinimumIsSatisfied(_ installed: String) {
        #expect(HostServiceRequirement.isSatisfied(by: installed))
    }

    @Test("主機較新仍可用(主機先更新、app 還沒更新)", arguments: ["0.29.2", "0.30.0", "0.99.9", "1.0.0", "2.3.4"])
    func newerHostStaysUsable(_ installed: String) {
        #expect(HostServiceRequirement.isSatisfied(by: installed))
    }

    @Test("比最低版本舊、沒回報或看不懂的版本不可用", arguments: ["0.29.0", "0.29.0-beta.9", "0.28.0", "0.26.0", "0.19.0", "0.4.0", "0.0.0", "", "garbage", "v0.29.1", "1.2.3.4"])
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
        #expect(HostServiceRequirement.isSatisfied(by: "0.29.1", features: ["herdr_theme", "conversation_channel"]))
        #expect(!HostServiceRequirement.isSatisfied(by: "0.29.1", features: ["herdr_theme"]))
        #expect(!HostServiceRequirement.isSatisfied(by: "9.0.0", features: []))
    }

    @Test("沒回報 features 不算有能力;版本不夠也不可用")
    func missingFeaturesOrOldVersionIsNotSatisfied() {
        #expect(!HostServiceRequirement.isSatisfied(by: "0.29.1", features: nil))
        #expect(!HostServiceRequirement.isSatisfied(by: "0.29.0", features: ["conversation_channel"]))
        #expect(!HostServiceRequirement.isSatisfied(by: nil, features: ["conversation_channel"]))
    }

    @Test("缺能力只在握手明確回報了 features 且沒有必要能力時成立(沒回報是未知,不先擋)")
    func lacksCapabilityOnlyWhenFeaturesAreReported() {
        #expect(HostServiceRequirement.lacksRequiredCapability(features: ["herdr_theme"]))
        #expect(HostServiceRequirement.lacksRequiredCapability(features: []))
        #expect(!HostServiceRequirement.lacksRequiredCapability(features: ["conversation_channel"]))
        #expect(!HostServiceRequirement.lacksRequiredCapability(features: nil))
    }
}
