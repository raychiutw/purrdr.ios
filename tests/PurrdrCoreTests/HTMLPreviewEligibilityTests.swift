import Testing
@testable import PurrdrCore

/// #772:程式碼區塊要不要出現「預覽」按鈕。
@Suite("HTML 預覽按鈕條件")
struct HTMLPreviewEligibilityTests {
    @Test("語言是 html 或 htm(不分大小寫、前後空白)且有內容:可預覽", arguments: ["html", "HTML", "Htm", " html "])
    func htmlLanguagesArePreviewable(_ language: String) {
        #expect(HTMLPreviewEligibility.canPreview(language: language, code: "<p>hi</p>"))
    }

    @Test("其他語言或沒有語言:不可預覽", arguments: [nil, "", "xml", "svg", "javascript", "htmlx", "text/html"] as [String?])
    func otherLanguagesAreNot(_ language: String?) {
        #expect(!HTMLPreviewEligibility.canPreview(language: language, code: "<p>hi</p>"))
    }

    @Test("空白內容:不可預覽")
    func blankCodeIsNot() {
        #expect(!HTMLPreviewEligibility.canPreview(language: "html", code: ""))
        #expect(!HTMLPreviewEligibility.canPreview(language: "html", code: " \n\t "))
    }

    @Test("超過大小上限:不可預覽(避免卡住 WebView)")
    func oversizedCodeIsNot() {
        let atLimit = String(repeating: "a", count: HTMLPreviewEligibility.maximumUTF8Bytes)
        #expect(HTMLPreviewEligibility.canPreview(language: "html", code: atLimit))
        #expect(!HTMLPreviewEligibility.canPreview(language: "html", code: atLimit + "a"))
    }

    @Test("上限以 UTF-8 位元組計,不是字元數")
    func limitIsInBytesNotCharacters() {
        let multibyte = String(repeating: "中", count: HTMLPreviewEligibility.maximumUTF8Bytes / 3 + 1)
        #expect(!HTMLPreviewEligibility.canPreview(language: "html", code: multibyte))
    }
}
