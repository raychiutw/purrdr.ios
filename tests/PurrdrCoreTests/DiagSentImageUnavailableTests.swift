import Foundation
import PurrdrCore
import Testing

/// 診斷(實機:送出的圖片顯示「這張圖片無法取得」、回音沒和對話紀錄那則合併)。
@Suite("診斷:送出的圖片")
struct DiagSentImageUnavailableTests {
    let path = "/var/folders/v1/abc/T/purrdr-uploads-501/a.jpg"

    func bubble(uploads: UploadList) -> UserBubble? {
        let items = Conversation.items(from: [TranscriptMessage(id: "u1", role: .user, date: nil, parts: [.text("x"), .images(1)], uploads: uploads)])
        guard case .user(let bubble)? = items.first else { return nil }
        return bubble
    }

    @Test("對照組:主機清單有路徑時,/var/folders 的上傳檔放行(候選 1、3 在 app 端排除)")
    func listedPathIsAllowed() throws {
        let bubble = try #require(bubble(uploads: UploadList(state: .found, text: "/cmd 文字", imageCount: 1, items: [.init(kind: .image, path: path)])))
        let scope = HostFileAccessScope(workingDirectories: ["/Users/ray/Projects/x"], mentionedPaths: [],
                                        promptMentionedPaths: HostFileAccessScope.promptMentionedPaths(in: [.user(bubble)]))
        #expect(HostFileAccessPolicy.decision(for: path, in: scope) == .allowed(HostFileTarget(path: path, root: nil, isUserUpload: true)))
    }

    /// 主機 0.27.0 對「標記與來源註記在同一行」的訊息回:Found、text 留著 `[Image: source: …]`、items 空、image_count 1
    /// (purrdr.host `tests/diag_sent_image.rs::inline_source_note_yields_upload_item`)。
    @Test("主機回 Found 但 items 空、文字留註記:回音要能配對,圖片要有路徑")
    func inlineSourceNoteFromHost() throws {
        let hostText = "/cmd 文字 [Image: source: \(path)]"
        let bubble = try #require(bubble(uploads: UploadList(state: .found, text: hostText, imageCount: 1, items: [])))
        let echo = PromptEcho(id: "e1", text: "/cmd 文字", date: Date(), state: .sent, knownUserIDs: [], imageCount: 1, imageFiles: ["a.jpg"], imagePaths: [path])
        var consumed: Set<String> = []
        #expect(EchoMatching.matches([echo], against: [bubble], consumed: &consumed).count == 1, "回音沒和對話紀錄那則合併(文字多了註記)")
        #expect(bubble.imagePaths == [path], "imageCount 1 卻沒有路徑 → UnavailableImageView(這張圖片無法取得)")
    }
}
