import PurrdrCore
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
}
