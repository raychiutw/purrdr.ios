import Testing

/// `UITextView(usingTextLayoutManager:)` 不執行子類別的屬性初值(模擬器實測:`Int` 是 0、`Bool` 是 false、
/// 物件是 nil),`MarkdownSegmentTextView` 只能用 `init(frame:textContainer:)` 建立(它本來就是 TextKit 2)。
@Suite("Markdown 文字視圖的建立方式")
struct SegmentTextViewInitGuardTests {
    @Test("程式與測試都不用 usingTextLayoutManager 建立它")
    func onlyDesignatedInit() {
        let files = SourceScan.files(.features) + SourceScan.files(.iosTests)
        let found = files.flatMap { $0.matches("MarkdownSegmentTextView(usingTextLayoutManager") }
        #expect(found.isEmpty, "改用 init(frame:textContainer:):\n\(SourceScan.report(found))")
    }
}
