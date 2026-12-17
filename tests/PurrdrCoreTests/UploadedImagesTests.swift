import Foundation
import PurrdrCore
import Testing

/// 讀回對話紀錄時的圖片與檔案(行為規格 F6.6、F7;spec #1401):只讀主機的上傳清單 `uploads`,不比對文字。
@Suite("對話紀錄中的上傳圖片")
struct UploadedImagesTests {
    func bubble(_ parts: [TranscriptPart], uploads: UploadList?) -> UserBubble? {
        let items = Conversation.items(from: [TranscriptMessage(id: "u1", role: .user, date: nil, parts: parts, uploads: uploads)])
        guard case .user(let bubble)? = items.first else { return nil }
        return bubble
    }

    @Test("主機的上傳清單:使用者打的字、圖片張數與路徑、檔案路徑都來自清單")
    func readsHostList() throws {
        let image = "/var/folders/zz/demo/T/purrdr-uploads-501/a-1.png"
        let file = "/var/folders/zz/demo/T/purrdr-uploads-501/report-1.pdf"
        let bubble = try #require(bubble(
            [.text("Look\n\n[Image #1]\n\(file)"), .images(1)],
            uploads: UploadList(state: .found, text: "Look", imageCount: 1, items: [.init(kind: .image, path: image), .init(kind: .file, path: file)])))
        #expect(bubble.text == "Look")
        #expect(bubble.displayText == "Look")
        #expect(bubble.imageCount == 1)
        #expect(bubble.imagePaths == [image])
        #expect(bubble.filePaths == [file])
    }

    @Test("只有圖片:文字是空的,仍是一則使用者訊息")
    func imageOnly() throws {
        let bubble = try #require(bubble(
            [.text("/Users/me/.purrdr/uploads/a-1.jpg")],
            uploads: UploadList(state: .found, text: "", imageCount: 1, items: [.init(kind: .image, path: "/Users/me/.purrdr/uploads/a-1.jpg")])))
        #expect(bubble.text == "")
        #expect(bubble.imageCount == 1)
    }

    @Test("沒有清單(舊版主機、沒有上傳)或 unknown:顯示原文,app 不從文字判讀圖片")
    func withoutListKeepsText() throws {
        let raw = "Compare\n\n/tmp/purrdr-uploads-501/a-1.png"
        let none = try #require(bubble([.text(raw)], uploads: nil))
        #expect(none.text == raw)
        #expect(none.imageCount == 0)
        #expect(none.imagePaths.isEmpty)
        let unknown = try #require(bubble([.text(raw)], uploads: UploadList(state: .unknown)))
        #expect(unknown.text == raw)
        #expect(unknown.imagePaths.isEmpty)
    }

    @Test("送出的 prompt 文字 = 打的字 + 空一行 + 每張一行絕對路徑;只有圖片時就是路徑")
    func composesPrompt() {
        #expect(UploadedImages.prompt(text: "hi", paths: []) == "hi")
        #expect(UploadedImages.prompt(text: "hi", paths: ["/a/x.jpg", "/a/y.jpg"]) == "hi\n\n/a/x.jpg\n/a/y.jpg")
        #expect(UploadedImages.prompt(text: "", paths: ["/a/x.jpg"]) == "/a/x.jpg")
    }

    @Test("列表預覽不顯示圖片路徑:用主機清單的文字")
    func previewHidesPaths() {
        let preview = Conversation.preview(of: [TranscriptMessage(
            id: "u1", role: .user, date: nil, parts: [.text("Look\n\n[Image #1]"), .images(1)],
            uploads: UploadList(state: .found, text: "Look", imageCount: 1))])
        #expect(preview?.text == "Look")
    }

    @Test("回音配對:氣泡的文字加檔案路徑 = 送出的 prompt")
    func echoMatchesWithFilePaths() {
        let file = "/tmp/purrdr-uploads-501/report-1.pdf"
        let bubble = UserBubble(id: "u1", text: "Read", date: nil, imageCount: 0, filePaths: [file])
        let echo = PromptEcho(id: "e1", text: "Read", date: Date(), knownUserIDs: [], filePaths: [file])
        var consumed: Set<String> = []
        #expect(EchoMatching.matches([echo], against: [bubble], consumed: &consumed).map(\.echoID) == ["e1"])
    }
}
