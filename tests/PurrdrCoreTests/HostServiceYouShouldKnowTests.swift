import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// You Should Know、Agent 偵測、模型目錄經主機服務(#783、raychiutw/purrdr.host#167):SSH 橋接與 HTTPS 共用,不再經 SSH 腳本。
/// 以記憶體主機服務驗證(照協定回應,不開 socket)。
@Suite("主機服務:You Should Know、Agent 偵測、模型目錄")
struct HostServiceYouShouldKnowTests {
    private static let version = "9c1185a5c5e9fc54612808977ee8f548b2258d31d2d3a2d1d2d6f5e6a7b8c9d0"
    private static let nextVersion = "4e07408562bedb8b60ce05c1decfe3ad16b72230967de01f640b7e4729b49fce"
    static let store = """
        {"sessions":[{"id":"1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed","view":{"kind":"offer","line":"Tests run in parallel","explanation":"Use .serialized.","shownAt":1763290000000}}],"known":[]}
        """

    private static func escaped(_ text: String) -> String {
        String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
    }

    private static func decode(_ json: String) -> HostServiceProtocol.ServerMessage {
        try! JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: Data(json.utf8))
    }

    /// 記憶體主機服務:依訊息回對應的結果(`you_should_know.*` 的版本固定,方便斷言)。
    private static func service(
        readOnly: Bool = false, found: Bool = true, unchanged: Bool = false, agents: [(String, Bool)] = [], cache: String? = nil,
        features: [String] = []
    ) -> InMemoryHostService {
        InMemoryHostService(readOnly: readOnly, features: features) { message in
            let id = message.requestID ?? ""
            switch message {
            case .youShouldKnowRead:
                if !found { return [decode(#"{"type":"you_should_know.read.result","request_id":"\#(id)","found":false}"#)] }
                if unchanged { return [decode(#"{"type":"you_should_know.read.result","request_id":"\#(id)","found":true,"unchanged":true,"version":"\#(version)"}"#)] }
                return [decode(
                    #"{"type":"you_should_know.read.result","request_id":"\#(id)","found":true,"version":"\#(version)","path":".claude/plugins/store/x.json","store":\#(escaped(store))}"#)]
            case .youShouldKnowAddKnown:
                return [decode(#"{"type":"you_should_know.add_known.result","request_id":"\#(id)","changed":true,"version":"\#(nextVersion)"}"#)]
            case .youShouldKnowKnewIt:
                return [decode(#"{"type":"you_should_know.knew_it.result","request_id":"\#(id)","version":"\#(nextVersion)"}"#)]
            case .youShouldKnowDismiss:
                return [decode(#"{"type":"you_should_know.dismiss.result","request_id":"\#(id)","version":"\#(nextVersion)"}"#)]
            case .youShouldKnowLearnMore:
                return [decode(#"{"type":"you_should_know.learn_more.result","request_id":"\#(id)","version":"\#(nextVersion)"}"#)]
            case .youShouldKnowRestore:
                return [decode(#"{"type":"you_should_know.restore.result","request_id":"\#(id)","restored":true}"#)]
            case .agentsInstalled:
                let list = agents.map { #"{"agent":"\#($0.0)","installed":\#($0.1)}"# }.joined(separator: ",")
                return [decode(#"{"type":"agents.installed.result","request_id":"\#(id)","agents":[\#(list)]}"#)]
            case .modelCatalogRead:
                let claude = cache.map { #","claude_cache":\#(escaped($0))"# } ?? ""
                return [decode(#"{"type":"model_catalog.read.result","request_id":"\#(id)","catalog":"{}"\#(claude)}"#)]
            default:
                return []
            }
        }
    }

    private static func connection(_ service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    private static let note = YouShouldKnowNote(
        sessionID: "1b9d6bcd-bbfd-4b2d-9b5d-ab8dfbbd4bed", kind: .offer, line: "Tests run in parallel", explanation: "Use .serialized.",
        tag: nil, shownAt: 1_763_290_000_000)

    // MARK: - You Should Know

    @Test("讀 store:沒有已知版本時不帶 known_version,store 原文交給既有解析,版本照主機給的")
    func readsStore() async throws {
        let service = Self.service()
        let host = HostServiceYouShouldKnow(connection: Self.connection(service))

        let result = try await host.read(ifChangedFrom: nil)

        guard case .store(let store, let version) = result else { Issue.record("應該是 store:\(result)"); return }
        #expect(store.notes.map(\.line) == ["Tests run in parallel"])
        #expect(version == Self.version)
        guard case .youShouldKnowRead(let sent)? = service.requests.first else { Issue.record("沒送 you_should_know.read"); return }
        #expect(sent.knownVersion == nil)
    }

    @Test("有已知版本:帶 known_version;主機回 unchanged 就不重讀")
    func skipsUnchanged() async throws {
        let service = Self.service(unchanged: true)
        let host = HostServiceYouShouldKnow(connection: Self.connection(service))

        let result = try await host.read(ifChangedFrom: Self.version)

        guard case .unchanged = result else { Issue.record("應該是 unchanged:\(result)"); return }
        guard case .youShouldKnowRead(let sent)? = service.requests.first else { Issue.record("沒送 you_should_know.read"); return }
        #expect(sent.knownVersion == Self.version)
    }

    @Test("主機上沒有 store(found 為 false)是 notFound,不是錯誤")
    func missingStore() async throws {
        let host = HostServiceYouShouldKnow(connection: Self.connection(Self.service(found: false)))

        guard case .notFound = try await host.read(ifChangedFrom: nil) else { Issue.record("應該是 notFound"); return }
    }

    @Test("早就知道:送 you_should_know.knew_it(帶 session、view 的 kind／line／shown_at 與 expected_version),回新版本")
    func knewItSendsExpectedVersion() async throws {
        let service = Self.service()
        let host = HostServiceYouShouldKnow(connection: Self.connection(service))

        let version = try await host.perform(.knewIt, on: Self.note, expectedVersion: Self.version)

        #expect(version == Self.nextVersion)
        guard case .youShouldKnowKnewIt(let sent)? = service.requests.first else { Issue.record("沒送 you_should_know.knew_it"); return }
        #expect(sent.sessionId == Self.note.sessionID)
        #expect(sent.kind == "offer")
        #expect(sent.line == "Tests run in parallel")
        #expect(sent.shownAt == 1_763_290_000_000)
        #expect(sent.expectedVersion == Self.version)
    }

    @Test("舊主機服務沒有 you_should_know_actions:略過與深入了解不提供也不送出")
    func oldHostServiceHidesDismissAndLearnMore() async throws {
        let service = Self.service()
        let host = HostServiceYouShouldKnow(connection: Self.connection(service))
        _ = try await host.read(ifChangedFrom: nil)

        #expect(host.supports(.knewIt))
        #expect(!host.supports(.dismiss))
        #expect(!host.supports(.learnMore))
        await #expect(throws: HostServiceError.unsupported("you_should_know")) {
            _ = try await host.perform(.dismiss, on: Self.note, expectedVersion: Self.version)
        }
        await #expect(throws: HostServiceError.unsupported("you_should_know")) {
            _ = try await host.perform(.learnMore, on: Self.note, expectedVersion: Self.version)
        }
        #expect(service.requests.count == 1, "只有 read,沒送略過或深入了解")
    }

    @Test("主機服務宣告 you_should_know_actions:讀過之後提供略過與深入了解,各送對應訊息並帶 expected_version")
    func newHostServiceOffersDismissAndLearnMore() async throws {
        let service = Self.service(features: ["you_should_know_actions"])
        let host = HostServiceYouShouldKnow(connection: Self.connection(service))
        #expect(!host.supports(.dismiss), "還沒讀過(不知道主機版本)先不提供")
        _ = try await host.read(ifChangedFrom: nil)
        #expect(host.supports(.dismiss))
        #expect(host.supports(.learnMore))

        #expect(try await host.perform(.dismiss, on: Self.note, expectedVersion: Self.version) == Self.nextVersion)
        #expect(try await host.perform(.learnMore, on: Self.note, expectedVersion: Self.version) == Self.nextVersion)

        guard case .youShouldKnowDismiss(let dismiss) = try service.requests.element(at: 1) else { Issue.record("沒送 dismiss"); return }
        #expect(dismiss.sessionId == Self.note.sessionID)
        #expect(dismiss.kind == "offer")
        #expect(dismiss.line == "Tests run in parallel")
        #expect(dismiss.shownAt == 1_763_290_000_000)
        #expect(dismiss.expectedVersion == Self.version)
        guard case .youShouldKnowLearnMore(let learn) = try service.requests.element(at: 2) else { Issue.record("沒送 learn_more"); return }
        #expect(learn.expectedVersion == Self.version)
        #expect(learn.line == "Tests run in parallel")
    }

    @Test("主機的錯誤碼對應註記的錯誤:衝突、找不到、store 壞了、註記已變", arguments: [
        (HostServiceProtocol.ErrorCode.youShouldKnowConflict, YouShouldKnowError.conflict),
        (.youShouldKnowNotFound, .storeNotFound),
        (.youShouldKnowInvalidStore, .invalidStore),
        (.youShouldKnowNoteChanged, .noteChanged),
    ])
    func mapsErrorCodes(code: HostServiceProtocol.ErrorCode, expected: YouShouldKnowError) async throws {
        let service = Self.service()
        service.fail("you_should_know.knew_it", code: code)
        let host = HostServiceYouShouldKnow(connection: Self.connection(service))

        await #expect(throws: expected) {
            _ = try await host.perform(.knewIt, on: Self.note, expectedVersion: Self.version)
        }
    }

    @Test("唯讀裝置的寫入被拒:回 readOnlyDevice,讀取不受影響")
    func readOnlyDeviceCannotWrite() async throws {
        let service = Self.service(readOnly: true)
        service.fail("you_should_know.knew_it", code: .readOnlyDevice)
        service.fail("you_should_know.restore", code: .readOnlyDevice)
        let host = HostServiceYouShouldKnow(connection: Self.connection(service))

        guard case .store = try await host.read(ifChangedFrom: nil) else { Issue.record("唯讀裝置應該讀得到"); return }
        await #expect(throws: HostServiceError.readOnlyDevice) {
            _ = try await host.perform(.knewIt, on: Self.note, expectedVersion: Self.version)
        }
        await #expect(throws: HostServiceError.readOnlyDevice) { try await host.restore() }
    }

    @Test("還原:送 you_should_know.restore")
    func restoreSendsMessage() async throws {
        let service = Self.service()
        try await HostServiceYouShouldKnow(connection: Self.connection(service)).restore()
        guard case .youShouldKnowRestore? = service.requests.first else { Issue.record("沒送 you_should_know.restore"); return }
    }

    // MARK: - Agent 偵測

    @Test("Agent 偵測:installed 為 true 的算裝了,不認得的 agent 忽略")
    func detectsInstalledAgents() async throws {
        let service = Self.service(agents: [("claude", true), ("codex", false), ("agy", true), ("future-agent", true)])

        let detected = try await Self.connection(service).installedAgents()

        #expect(detected == [.claude, .agy])
    }

    @Test("一個都沒裝是空集合;連不上則丟錯(兩者可分辨)")
    func noneInstalledIsDistinctFromUnreachable() async throws {
        let none = Self.service(agents: [("claude", false), ("codex", false)])
        #expect(try await Self.connection(none).installedAgents().isEmpty)

        let down = InMemoryHostService.unreachable()
        await #expect(throws: (any Error).self) { _ = try await Self.connection(down).installedAgents() }
    }

    // MARK: - 模型目錄

    @Test("模型目錄:回主機上 Claude Code 的快取原文;沒有快取是 nil")
    func readsClaudeCache() async throws {
        let cache = #"{"catalog":{"config":{"models":[]}}}"#
        let withCache = HostServiceModelCatalogReader(connection: Self.connection(Self.service(cache: cache)))
        #expect(try await withCache.readCache() == Data(cache.utf8))

        let withoutCache = HostServiceModelCatalogReader(connection: Self.connection(Self.service()))
        #expect(try await withoutCache.readCache() == nil)
    }
}
