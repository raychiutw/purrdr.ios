import Foundation
import Testing

/// 訊息選單的「回覆」取代文字選單的「引用」「引用整則」(#1525、#1522 Q7):畫面不能再把它們加回來。
/// 引用進輸入框的機制(`ConversationModel.quote`)留著,只給「回覆」用。
/// 掃的是字串字面值 token(不看註解),字串 catalog 的多餘 key 由 `scripts/strings.sh check` 擋。
@Suite("訊息選單沒有引用(原始碼守門)")
struct NoQuoteMenuGuardTests {
    @Test("畫面沒有標題是「Quote」「Quote Message」的選單項目")
    func noQuoteMenuItems() {
        let files = SourceScan.files(.features)
        #expect(files.count > 50, "掃描沒有抓到畫面檔,守門會空轉")
        let hits = SourceScan.find([#""Quote""#, #""Quote Message""#], in: files)
        #expect(hits.isEmpty, "引用已由訊息選單的「回覆」取代:\n\(SourceScan.report(hits))")
    }
}
