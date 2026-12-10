import Foundation
import Testing

@testable import PurrdrCore

/// 畫面解析熱路徑(#585):即時預覽每行都會去 ANSI;正規式要是常數、沒有 ESC 就略過。
@Suite("畫面解析熱路徑")
struct ScreenParsingHotPathTests {
    private static var recordedScreen: String { PromptSuggestionTests.screen("typed") }

    @Test("沒有 ESC 的文字原樣回傳")
    func plainTextUnchanged() {
        let plain = "line one\r\n  ❯ 1. Yes\r\n[Image #3] done"
        #expect(ANSIText.strip(plain) == plain)
    }

    @Test("上傳圖片標記:有標記的行去掉標記、整行只剩標記時略過")
    func imageMarkerStillStripped() {
        let result = UploadedImages.extract(from: "看 [Image #2] 這個\n[Image #3]\n結尾")
        #expect(result.text == "看  這個\n結尾")
    }
}
