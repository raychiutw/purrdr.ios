import PurrdrCore
import PurrdrFeatures
import Testing

/// 已配對裝置列的「目前連線」文字(#1221):nil(舊主機不知道)不顯示、空陣列說沒有連線、多條全列。
@Suite("已配對裝置的目前連線文字")
struct PairedDeviceConnectionTextTests {
    @Test("nil:舊主機不知道,不顯示任何東西")
    func unknownShowsNothing() {
        #expect(PairedDeviceConnection.text(for: nil) == nil)
    }

    @Test("空陣列:目前沒有連線")
    func emptyMeansNotConnected() {
        #expect(PairedDeviceConnection.text(for: []) == "Not connected right now")
    }

    @Test("單一與多條傳輸全部列出,照主機給的順序")
    func listsAll() {
        #expect(PairedDeviceConnection.text(for: [.relay]) == "Connected now: Relay")
        #expect(PairedDeviceConnection.text(for: [.https, .relay, .ssh]) == "Connected now: HTTPS, Relay, SSH")
    }

    @Test("不認得的傳輸顯示原字串")
    func unknownTransportShowsRawName() {
        #expect(PairedDeviceConnection.text(for: [.unknown("quic")]) == "Connected now: quic")
    }
}
