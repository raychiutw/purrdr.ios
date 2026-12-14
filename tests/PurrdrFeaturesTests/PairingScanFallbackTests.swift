import Testing
@testable import PurrdrFeatures

@Suite("掃描畫面的備案動作")
struct PairingScanFallbackTests {
    @Test("只有手動輸入的流程提供「改手動輸入」,中繼模式只有關閉")
    func onlyManualEntryOffersManualEntry() {
        #expect(PairingScanFallback.manualEntry.offersManualEntry)
        #expect(!PairingScanFallback.close.offersManualEntry)
        #expect(PairingScanFallback.manualEntry.buttonIdentifier == "scanner.manual")
        #expect(PairingScanFallback.close.buttonIdentifier != "scanner.manual")
    }

    @Test("中繼配對傳入關閉,其他流程維持預設的手動輸入")
    func relayScannerPassesClose() throws {
        let relay = try SourceScan.file("RelayPairingView.swift")
        #expect(relay.contains("fallback: .close"))
        let guide = try SourceScan.file("AddHostGuideView.swift")
        #expect(!guide.contains("fallback: .close"))
    }

    @Test("底部兩顆按鈕的畫面共用底部動作列,不各自拼湊")
    func bottomBarsShareTheSameContainer() throws {
        for name in ["RelaySetupView.swift", "RelayPairingView.swift"] {
            let file = try SourceScan.file(name)
            #expect(file.contains("bottomActionBar()"), "\(name) 底部要用 bottomActionBar()")
            #expect(file.contains("barSecondaryButton()"), "\(name) 底部次要鈕要用 barSecondaryButton()")
        }
    }
}
