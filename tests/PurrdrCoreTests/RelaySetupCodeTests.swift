import Foundation
import PurrdrCore
import Testing

/// 中繼設定碼(purrdr.host#ADR-0032):格式與主機端的解析規則一致,金鑰只在產生時短暫持有。
@Suite("中繼設定碼:產生與主機端格式一致")
struct RelaySetupCodeTests {
    private static let fixedKey = Data(0..<32)
    private static let serviceURL = "https://purrdr-relay.example.workers.dev"
    /// 以 ADR-0032 的演算法獨立算出(key = 00..1f)。
    private static let expectedCode =
        "purrdr-relay-v1:AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh9odHRwczovL3B1cnJkci1yZWxheS5leGFtcGxlLndvcmtlcnMuZGV2eSNwdw"
    private static let expectedRoomID = "630dcd2966c4336691125448bbb25b4ff412a49c732db2c8abc1b8581bd710dd"

    @Test("固定金鑰與網址:設定碼與房間 id 等於獨立算出的向量")
    func matchesKnownVector() throws {
        let setup = try #require(RelaySetupCode.make(relayURL: Self.serviceURL, key: Self.fixedKey))

        #expect(setup.code == Self.expectedCode)
        #expect(setup.roomID == Self.expectedRoomID)
    }

    @Test("wss 網址(中繼服務清單存的格式)換成 https 寫進設定碼")
    func webSocketURLIsWrittenAsHTTPS() throws {
        let setup = try #require(RelaySetupCode.make(relayURL: "wss://purrdr-relay.example.workers.dev", key: Self.fixedKey))

        #expect(setup.code == Self.expectedCode)
    }

    @Test("沒給金鑰時用亂數:兩次的設定碼與房間 id 都不同")
    func randomKeysDiffer() throws {
        let first = try #require(RelaySetupCode.make(relayURL: Self.serviceURL))
        let second = try #require(RelaySetupCode.make(relayURL: Self.serviceURL))

        #expect(first.code != second.code)
        #expect(first.roomID != second.roomID)
        #expect(first.roomID.count == 64)
    }

    @Test("網址不合格:不產生設定碼", arguments: [
        "http://purrdr-relay.example.workers.dev", "https://purrdr-relay.example.workers.dev/", "https://a.example/path",
        "https://a.example?x=1", "https://user@example.com", "https://a b.example", "", "not a url",
    ])
    func invalidURLProducesNothing(url: String) {
        #expect(RelaySetupCode.make(relayURL: url, key: Self.fixedKey) == nil)
    }

    @Test("金鑰不是 32 bytes:不產生設定碼")
    func wrongKeyLength() {
        #expect(RelaySetupCode.make(relayURL: Self.serviceURL, key: Data(0..<31)) == nil)
    }

    @Test("主機的指令:設定碼不放在命令列,指令只有 purrdr relay set")
    func commandNeverCarriesTheCode() throws {
        let setup = try #require(RelaySetupCode.make(relayURL: Self.serviceURL, key: Self.fixedKey))

        #expect(RelaySetupCode.hostCommand == "purrdr relay set")
        #expect(!RelaySetupCode.hostCommand.contains(setup.code))
    }

    @Test("設定碼的字串表示不含金鑰:description 與 debugDescription 只有遮蔽文字")
    func descriptionRedactsTheCode() throws {
        let setup = try #require(RelaySetupCode.make(relayURL: Self.serviceURL, key: Self.fixedKey))

        #expect(!"\(setup)".contains("AAECAwQF"))
        #expect(!String(reflecting: setup).contains("AAECAwQF"))
    }
}
