import Foundation
import PurrdrCore
import PurrdrHTTPS
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導的「用中繼配對」入口(#1045):只對開通中繼模式的會員出現。
@MainActor
@Suite("新增主機引導:用中繼配對入口")
struct AddHostGuideRelayTests {
    static func guide(available: Bool, attached: Bool = true) -> AddHostGuideModel {
        let guide = AddHostGuideModel(store: MemoryHostStore(), makeChannel: ChannelFactory().make)
        if attached {
            let model = RelayPairingModel(
                isAvailable: { available }, deviceName: "iPhone",
                pair: { _, _, _ in AsyncThrowingStream<RelayPairingStatus, any Error> { $0.finish() } },
                saveHost: { _, _ in })
            guide.attachRelayPairing(model)
        }
        return guide
    }

    @Test("未開通的會員、未登入者、沒有中繼執行設定:完全看不到「用中繼配對」")
    func hiddenUnlessAvailable() {
        #expect(Self.guide(available: false).offersRelayPairing == false)
        #expect(Self.guide(available: true, attached: false).offersRelayPairing == false)
        #expect(Self.guide(available: true).offersRelayPairing == true)
    }
}
