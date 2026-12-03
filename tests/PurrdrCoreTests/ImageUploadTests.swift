import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 圖片上傳(行為規格 F7、§8.4;ADR-0003:無 SFTP,bytes 走 exec 的 stdin)。
///
/// 主機腳本在本機以真的 `/bin/sh` 跑，家目錄是暫存資料夾(`LocalShellHost`),絕不碰真正的家目錄。
@Suite("圖片上傳")
struct ImageUploadTests {
    static let name = HostUploadName("mh1a2b3c-k9x2m4p7.jpg")!

    @Test("檔名只接受 [A-Za-z0-9-]+.(jpg|png)")
    func validatesFileNames() {
        #expect(UploadFileName("abc-123.jpg") != nil)
        #expect(UploadFileName("ABC.png") != nil)
        #expect(UploadFileName("../x.jpg") == nil)
        #expect(UploadFileName(".hidden.jpg") == nil)
        #expect(UploadFileName("a b.jpg") == nil)
        #expect(UploadFileName("a.gif") == nil)
        #expect(UploadFileName("a.jpg.sh") == nil)
        #expect(UploadFileName("a'b.jpg") == nil)
    }

    @Test("產生的檔名是 <時間 base36>-<8 個 base36 亂數>.jpg")
    func generatesFileNames() {
        var random = SystemRandomNumberGenerator()
        let name = UploadFileName.make(date: Date(timeIntervalSince1970: 1_800_000_000), random: &random)
        let parts = name.value.dropLast(".jpg".count).split(separator: "-")
        #expect(name.value.hasSuffix(".jpg"))
        #expect(parts.count == 2)
        #expect(parts.first == Substring(String(1_800_000_000_000, radix: 36)))
        #expect(parts.last?.count == 8)
        #expect(UploadFileName(name.value) == name)
    }
}
