import Testing

/// Demo 模式的入口只有兩處(#741):首次導覽頁與帳號與設定的開關。
/// 舊入口(Agent 列表空狀態、新增主機引導、主機 tab 的「移除範例主機」、自動出現的範例主機)的字串與符號不能再回來。
@Suite("Demo 入口守門")
struct DemoEntryScanTests {
    static let legacyStrings = [
        #""Try the Demo""#, #""Remove Demo Host""#, #""Remove the Demo Host?""#, #""Add Your Own Host""#,
        #""hosts.demo.remove""#, #""hosts.demo.remove.confirm""#, #""hosts.demo.addOwn""#,
        #""agentList.tryDemo""#, #""guide.tryDemo""#,
    ]
    static let legacySymbols = [
        "enterDemo", "removeDemo", "demoEntered", "demoEnteredDidChange", "welcomeTryDemo", "onTryDemo", "confirmingRemoveDemo",
        "confirmRemoveDemo", "tryDemo",
    ]

    @Test("畫面原始碼沒有舊的 Demo 入口字串")
    func noLegacyEntryStrings() {
        let files = SourceScan.files(.features)
        #expect(files.count > 10)
        let hits = SourceScan.find(Self.legacyStrings, in: files)
        #expect(hits.isEmpty, "Demo 入口只有首次導覽頁與帳號與設定的開關:\n\(SourceScan.report(hits))")
    }

    @Test("畫面原始碼沒有舊的 Demo 入口符號")
    func noLegacyEntrySymbols() {
        let hits = SourceScan.find(Self.legacySymbols, in: SourceScan.files(.features))
        #expect(hits.isEmpty, "舊的 Demo 入口符號回來了:\n\(SourceScan.report(hits))")
    }

    @Test("Demo 的入口只在首次導覽頁與帳號與設定:開啟 Demo 模式只有這兩處呼叫")
    func startDemoModeCallers() {
        let callers = SourceScan.files(.features).filter { $0.contains("startDemoMode") && $0.name != "TopNavigationModel.swift" }
        #expect(
            Set(callers.map(\.name)) == ["TopNavigationView.swift", "RootPromptInterruptions.swift"],
            "開啟 Demo 模式只能由設定經 TopNavigationView、導覽頁經打斷(RootPromptInterruptions)接上")
    }
}
