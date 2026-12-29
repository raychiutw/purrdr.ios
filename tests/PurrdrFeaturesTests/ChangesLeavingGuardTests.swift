import Testing

/// 離開變更頁要取消正在進行的確認(#1723):畫面接線掃原始碼,取消後的行為在 `ChangesModelTests`。
@Suite("變更頁離開畫面")
struct ChangesLeavingGuardTests {
    @Test("送出列與確認評論 sheet 消失時都取消確認")
    func disappearingCancelsReview() throws {
        let file = try SourceScan.file("ChangesView.swift")
        for name in ["ChangesReviewSending", "ChangesRecheckSheet"] {
            let body = try #require(file.declaration("struct", name))
            #expect(body.contains(".onDisappear { model.cancelReview() }"), "\(name)")
        }
    }
}
