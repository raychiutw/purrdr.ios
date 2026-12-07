import AVFoundation
import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 使用者送出的圖片與影片縮圖(#937)。
@Suite("送出的圖片與影片縮圖")
struct SentImageThumbnailTests {
    private let version = HostFileVersion(checksum: "v1")

    @Test("主機服務太舊:不能只留標籤,要說明更新主機服務後才看得到縮圖")
    func unsupportedExplainsUpdate() {
        let display = SentImageDisplay(state: .unsupported)
        #expect(display.note == "Update the host service to see thumbnails.")
        #expect(!display.isLoading)
        #expect(!display.offersRetry)
    }

    @Test("讀取失敗:有重試入口;解碼失敗同樣可重試")
    func failureOffersRetry() {
        let failed = SentImageDisplay(state: .failed)
        #expect(failed.note == "Couldn’t load the image.")
        #expect(failed.offersRetry)
        let undecodable = SentImageDisplay(state: .loaded(Data([1]), version: version), decodeFailed: true)
        #expect(undecodable.note == "Couldn’t load the image.")
        #expect(undecodable.offersRetry)
        #expect(!undecodable.isLoading)
    }

    @Test("載入中與超過自動載入上限")
    func loadingAndOverLimit() {
        #expect(SentImageDisplay(state: nil).isLoading)
        #expect(SentImageDisplay(state: .loading).isLoading)
        #expect(SentImageDisplay(state: .loaded(Data([1]), version: version)).isLoading)
        #expect(SentImageDisplay(state: .loaded(Data([1]), version: version)).note == nil)
        let over = SentImageDisplay(state: .overAutomaticLimit(size: 9 * 1024 * 1024))
        #expect(over.offersLoad)
        #expect(!over.offersRetry)
        #expect(SentImageDisplay(state: .missing).note == "This file is no longer on the host.")
    }

    @Test("影片第一格:真的 AVFoundation 解出縮圖,長邊不超過上限;壞檔回 nil")
    func firstFrame() async throws {
        let source = try await GeneratedVideo.make(seconds: 1, size: CGSize(width: 720, height: 1280))
        defer { try? FileManager.default.removeItem(at: source) }
        let frame = try #require(await VideoFirstFrame.extract(from: source, maxPixels: 320))
        #expect(max(frame.width, frame.height) <= 320)
        #expect(frame.height > frame.width)

        let bogus = FileManager.default.temporaryDirectory.appending(path: "bogus-\(UUID().uuidString).mov")
        try Data("not a video".utf8).write(to: bogus)
        defer { try? FileManager.default.removeItem(at: bogus) }
        #expect(await VideoFirstFrame.extract(from: bogus, maxPixels: 320) == nil)
    }
}

/// 沒有本機副本也沒有路徑的圖片(#1066):說明白話的原因,不是只剩「Image」字樣。
@Suite("無法取得的圖片說明")
struct UnavailableImageNoteTests {
    @Test("說明是「這張圖片無法取得」,不是空字串或只有標籤")
    func noteExplains() {
        #expect(UnavailableImageNote.text == "This image isn’t available.")
        #expect(UnavailableImageNote.text != "Image")
    }
}
