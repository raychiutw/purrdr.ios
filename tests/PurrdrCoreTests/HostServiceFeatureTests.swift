import PurrdrCore
import Testing

/// 主機服務版本的比較(門檻只有單一最低版本,見 `HostServiceRequiredVersionTests`)。
@Suite("主機服務版本門檻")
struct HostServiceFeatureTests {
    @Test("版本依數字比較，缺的段補 0、預發行標記不比")
    func versionsCompareNumerically() throws {
        let tenth = try #require(HostServiceVersion("0.10.0"))
        let ninth = try #require(HostServiceVersion("0.9.9"))

        #expect(ninth < tenth)
        #expect(HostServiceVersion("1.2") == HostServiceVersion("1.2.0"))
        #expect(HostServiceVersion("0.4.0-beta.1") == HostServiceVersion("0.4.0"))
        #expect(tenth.description == "0.10.0")
    }

    @Test("看不懂的版本字串讀成 nil")
    func unreadableVersionsAreNil() {
        for text in ["", "abc", "1.x.0", "1.2.3.4", "1..2"] {
            #expect(HostServiceVersion(text) == nil, "\(text)")
        }
    }
}
