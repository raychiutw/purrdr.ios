import PurrdrCore
import Testing

/// app 要求的主機服務最低版本(#778):取所有功能門檻的最大值,太舊的主機服務一律走更新流程。
@Suite("主機服務要求的最低版本")
struct HostServiceRequiredVersionTests {
    @Test("等於所有功能最低版本的最大值")
    func isTheHighestFeatureMinimum() {
        #expect(HostServiceFeature.highestRequiredVersion == HostServiceFeature.allCases.map(\.minimumVersion).max())
    }

    @Test("至少是目前最新功能(0.19.0)的門檻")
    func coversNewestFeature() {
        #expect(HostServiceFeature.highestRequiredVersion >= HostServiceVersion(0, 19, 0))
    }
}
