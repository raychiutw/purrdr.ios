import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

/// 新增主機引導的「用中繼配對」入口(#1045):只對開通中繼模式的會員出現;匯入帶中繼欄位的 QR 時自動接著配對。
@MainActor
@Suite("新增主機引導:用中繼配對入口")
struct AddHostGuideRelayTests {
    static let link = URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA&relay_key_hash=\(RelayPairingModelTests.keyHash)&host_fingerprint=\(RelayPairingModelTests.fingerprint)")!
    static let plainLink = URL(string: "purrdr://pair?address=https%3A%2F%2Fstudio.example.ts.net&code=K7QM-2XPA")!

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

    @Test("匯入帶中繼欄位的 QR 且入口可用:記下要自動開始的配對,交給畫面後清掉")
    func importedRelayLinkStartsPairing() throws {
        let guide = Self.guide(available: true)

        guide.prepareRelayPairing(from: Self.link)
        let invitation = try #require(guide.consumeRelayInvitation())

        #expect(invitation.relay?.keyHash == RelayPairingModelTests.keyHash)
        #expect(guide.consumeRelayInvitation() == nil)
    }

    @Test("匯入的 QR 沒有中繼欄位,或入口不可用:維持原本的 HTTPS 配對,不自動開始中繼配對")
    func importedLinkOtherwiseUnchanged() {
        let plain = Self.guide(available: true)
        plain.prepareRelayPairing(from: Self.plainLink)
        #expect(plain.consumeRelayInvitation() == nil)

        let unavailable = Self.guide(available: false)
        unavailable.prepareRelayPairing(from: Self.link)
        #expect(unavailable.consumeRelayInvitation() == nil)
    }
}
