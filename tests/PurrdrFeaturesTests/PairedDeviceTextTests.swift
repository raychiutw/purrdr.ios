import Foundation
import PurrdrCore
import PurrdrFeatures
import Testing

@Suite("已配對裝置的文字")
struct PairedDeviceTextTests {
    static func device(
        _ name: String, transports: [ConnectedTransport]? = [], last: PairedDeviceLastConnection = .unknown, authorized: ConnectedTransport? = nil
    ) -> PairedDeviceRecord {
        PairedDeviceRecord(
            id: name, name: name, isReadOnly: false, pairedAt: Date(timeIntervalSince1970: 1_793_521_800), isCurrentDevice: false,
            connectedTransports: transports, lastConnection: last, authorizedTransport: authorized)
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

    @Test("授權時的連線方式:三種各自寫出,主機不知道就不顯示", arguments: [
        (ConnectedTransport.https, "Authorized using HTTPS"), (.ssh, "Authorized using SSH"), (.relay, "Authorized using Relay Mode"), (nil, nil),
    ] as [(ConnectedTransport?, String?)])
    func authorizedTransport(transport: ConnectedTransport?, expected: String?) {
        let line = PairedDeviceText.lines(for: Self.device("A", authorized: transport)).first { $0.hasPrefix("Authorized") }
        #expect(line == expected)
    }

    @Test("連線狀態那一行:正在連線、最後連線時間、從未連線;主機沒有時間就照舊說沒有連線,連狀態都不知道就不顯示", arguments: [
        ([ConnectedTransport.relay], PairedDeviceLastConnection.at(.distantPast), "Connected now: Relay Mode"),
        ([.https], .unknown, "Connected now: HTTPS"),
        ([], .never, "Never connected"),
        (nil, .never, "Never connected"),
        ([], .unknown, "Not connected right now"),
        (nil, .unknown, nil),
    ] as [([ConnectedTransport]?, PairedDeviceLastConnection, String?)])
    func connectionStatus(transports: [ConnectedTransport]?, last: PairedDeviceLastConnection, expected: String?) {
        #expect(PairedDeviceConnection.text(for: Self.device("A", transports: transports, last: last)) == expected)
    }

    @Test("最後連線寫出日期與時間")
    func lastConnectedTime() throws {
        let date = Date(timeIntervalSince1970: 1_794_312_005)
        let text = try #require(PairedDeviceConnection.text(for: Self.device("A", last: .at(date))))
        #expect(text == "Last connected \(date.formatted(date: .abbreviated, time: .shortened))")
    }

    @Test("確認內容逐支寫出名稱、授權方式與最後連線")
    func confirmationNamesAndLastConnection() {
        let message = PairedDeviceText.message(for: [
            Self.device("iPhone 17 · Purrdr", last: .never, authorized: .relay), Self.device("iPad", transports: [.ssh], last: .never),
        ])
        #expect(message.hasPrefix("iPhone 17 · Purrdr\nAuthorized using Relay Mode\nNever connected\n\niPad\nConnected now: SSH\n\n"))
    }
}
