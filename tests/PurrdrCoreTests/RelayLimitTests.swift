import Foundation
import PurrdrCore
import PurrdrHTTPS
import Synchronization
import Testing

/// 中繼模式的裝置已滿(#980):錯誤分類與重撥等待。
@Suite("中繼模式:裝置上限")
struct RelayLimitTests {
    @Test("限制類錯誤:裝置已滿;一般連線失敗、金鑰失效與任何關閉碼都不是")
    func limitClassification() {
        #expect(RelayConnectionError.deviceLimit.isLimit)
        #expect(!RelayConnectionError.pairingInvalid.isLimit)
        #expect(!RelayConnectionError.handshakeFailed.isLimit)
        #expect(!RelayConnectionError.closed(code: 1006).isLimit)
        #expect(!RelayConnectionError.closed(code: 4429).isLimit)
    }

    @Test("重撥等待:一律 300 秒")
    func retryDelays() {
        #expect(RelayConnectionError.deviceLimit.retryDelay == 300)
        #expect(RelayConnectionError.closed(code: 4429).retryDelay == 300)
    }
}
