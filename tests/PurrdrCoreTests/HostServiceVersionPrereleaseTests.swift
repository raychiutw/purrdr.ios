import PurrdrCore
import Testing

/// 預發行版號(`0.23.0-beta.2`)的更新順序(#883):門檻比較(`<`、`==`)仍只看數字,更新判斷用 `precedes`。
@Suite("主機服務版本:預發行排序(#883)")
struct HostServiceVersionPrereleaseTests {
    private static func v(_ text: String) throws -> HostServiceVersion {
        try #require(HostServiceVersion(text))
    }

    @Test("同一組數字:beta 比正式版舊,beta.2 比 beta.1 新,beta.10 比 beta.2 新")
    func prereleaseOrdering() throws {
        #expect(try Self.v("0.23.0-beta.2").precedes(Self.v("0.23.0")))
        #expect(try !Self.v("0.23.0").precedes(Self.v("0.23.0-beta.2")))
        #expect(try Self.v("0.23.0-beta.1").precedes(Self.v("0.23.0-beta.2")))
        #expect(try Self.v("0.23.0-beta.2").precedes(Self.v("0.23.0-beta.10")))
        #expect(try !Self.v("0.23.0-beta.2").precedes(Self.v("0.23.0-beta.2")))
    }

    @Test("數字較大的永遠較新,不論有沒有預發行標記")
    func numbersWin() throws {
        #expect(try Self.v("0.22.0").precedes(Self.v("0.23.0-beta.1")))
        #expect(try !Self.v("0.23.0-beta.2").precedes(Self.v("0.22.0")))
        #expect(try Self.v("0.23.0-beta.9").precedes(Self.v("0.23.1")))
    }

    @Test("門檻比較不受預發行影響(0.19.0-beta.1 仍算 0.19.0)")
    func gatingIgnoresPrerelease() throws {
        #expect(try Self.v("0.19.0-beta.1") == Self.v("0.19.0"))
        #expect(try Self.v("0.19.0-beta.1") >= Self.v("0.19.0"))
    }

    @Test("description 保留預發行標記;看不懂的預發行標記讀成 nil")
    func descriptionAndInvalid() throws {
        #expect(try Self.v("0.23.0-beta.2").description == "0.23.0-beta.2")
        #expect(try Self.v("0.23.0").description == "0.23.0")
        for text in ["0.23.0-", "0.23.0-beta..2", "0.23.0-be ta"] {
            #expect(HostServiceVersion(text) == nil, "\(text)")
        }
    }
}
