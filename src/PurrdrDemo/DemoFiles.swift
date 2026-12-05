import Foundation

/// Demo 主機家目錄裡的範例檔案內容,由主機服務傳輸(`DemoHostServiceTransport`)回應時使用:
/// herdr 的 `config.toml`(主題)與「You should know」的 store。
/// 主機上的檔案讀寫都經主機服務(#783),Demo 主機不再回應 SSH 的主機檔案指令。
enum DemoFiles {
    /// herdr 的設定：Demo 用 tokyo-night(主機主題，#23)。
    static let sampleHerdrConfig = """
        # herdr config (Purrdr demo)
        [theme]
        name = "tokyo-night"

        """
    static let youShouldKnowStore = ".claude/plugins/store/cc-plugin-you-should-know_builtin-d3m0d3m0d3m0.json"
    /// 「You should know」的 store(#23):給 ledger(w1:p1)的一則註記(內容自己寫的)。
    static let sampleYouShouldKnow = """
        {"sessions":[{"id":"d3m0d3m0-0000-4000-8000-000000000001","view":{"kind":"offer",\
        "line":"Decimal keeps cents exact where Double rounds them","explanation":\
        "Double stores binary fractions, so 0.1 + 0.2 isn't 0.3. Swift's Decimal works in base 10, which is why money totals stay exact.",\
        "shownAt":1763280000000}}],"known":[],"typedPastInARow":0,"looksToSkip":0}
        """
}
