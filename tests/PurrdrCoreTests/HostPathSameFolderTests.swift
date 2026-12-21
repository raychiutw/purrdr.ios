import PurrdrCore
import Testing

/// 兩個主機路徑是不是同一個資料夾:POSIX 分大小寫,Windows 磁碟機路徑不分,`\` 與 `/`、結尾分隔符號不影響(#1554)。
@Suite("主機路徑:同一個資料夾")
struct HostPathSameFolderTests {
    @Test("同一個資料夾的判斷(表格)", arguments: [
        ("/Users/demo/app", "/Users/demo/app", true),
        ("/Users/demo/app/", "/Users/demo/app", true),
        ("/Users/demo/app", "/Users/demo/App", false),
        ("/", "/", true),
        ("/Users/demo/app", "/Users/demo", false),
        ("C:\\Users\\demo\\app", "c:/users/demo/app/", true),
        ("C:\\Users\\demo\\app\\", "C:\\Users\\demo\\other", false),
        ("C:\\", "c:/", true),
        ("C:\\Users", "/Users", false),
    ])
    func sameFolder(a: String, b: String, expected: Bool) {
        #expect(HostPathSyntax.isSameFolder(a, b) == expected)
    }
}
