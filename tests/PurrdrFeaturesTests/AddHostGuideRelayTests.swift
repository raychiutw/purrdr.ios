import Foundation
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導的「中繼模式」入口(#1330、purrdr.host#329):不需要登入或 Cloudflare 權杖,有引導 model 就出現。
@MainActor
@Suite("新增主機引導:中繼模式入口")
struct AddHostGuideRelayTests {
    static func setup() -> RelaySetupModel {
        let binding = RelayBindingModel(
            services: InMemoryRelayServiceStore(), tokens: InMemoryRelayTokenStore(),
            transport: RelaySetupModelTests.NoCloudflare(), artifact: nil)
        let pairing = RelayPairingModel(
            deviceName: "iPhone", pair: { _, _, _ in AsyncThrowingStream<RelayPairingStatus, any Error> { $0.finish() } },
            saveHost: { _, _, _, _ in })
        return RelaySetupModel(binding: binding, pairing: pairing)
    }

    @Test("沒有中繼執行設定的組合(Demo、測試):看不到「中繼模式」")
    func hiddenWithoutSetupModel() {
        let guide = AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make)

        #expect(guide.offersRelaySetup == false)
    }

    @Test("中繼引導的安裝步驟預設帶出引導已選的主機系統(先接上或後選都一樣)")
    func relaySetupDefaultsToTheChosenSystem() {
        let guide = AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make)
        guide.attachRelaySetup(Self.setup())
        guide.choose(.windows)
        #expect(guide.relaySetup?.system == .windows)

        let later = AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make)
        later.choose(.linux)
        later.attachRelaySetup(Self.setup())
        #expect(later.relaySetup?.system == .linux)
    }

    @Test("有引導 model:出現,不看是否登入、也不要求先有中繼服務")
    func shownWhenAttached() {
        let guide = AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make)
        guide.attachRelaySetup(Self.setup())

        #expect(guide.offersRelaySetup)
        #expect(guide.relaySetup?.services.isEmpty == true)
    }
}
