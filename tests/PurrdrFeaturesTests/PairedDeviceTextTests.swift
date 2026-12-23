import Foundation
import PurrdrCore
import PurrdrFeatures
import Testing

@Suite("清除裝置授權的確認文字")
struct PairedDeviceTextTests {
    static func device(_ name: String, transports: [ConnectedTransport]? = []) -> PairedDeviceRecord {
        PairedDeviceRecord(
            id: name, name: name, isReadOnly: false, pairedAt: Date(timeIntervalSince1970: 1_793_521_800), isCurrentDevice: false,
            connectedTransports: transports)
    }

    @Test("一支裝置:標題寫出名稱,說明要重新配對才能再連線")
    func singleDevice() {
        let devices = [Self.device("Old iPhone")]
        #expect(PairedDeviceText.title(for: devices) == "Clear the authorization for “Old iPhone”?")
        #expect(PairedDeviceText.message(for: devices).contains("until it’s paired again"))
        #expect(!PairedDeviceText.message(for: devices).contains("will be disconnected"))
    }

    @Test("多支裝置:標題寫數量,內容逐支列出名稱;有正在連線的多一句")
    func severalDevices() {
        let devices = [Self.device("Old iPhone"), Self.device("iPad", transports: [.relay])]
        let message = PairedDeviceText.message(for: devices)
        #expect(PairedDeviceText.title(for: devices) == "Clear the authorizations for 2 devices?")
        #expect(message.contains("Old iPhone"))
        #expect(message.contains("iPad"))
        #expect(message.contains("will be disconnected"))
        #expect(message.contains("until they’re paired again"))
    }
}
