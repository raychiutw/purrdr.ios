import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// #901:聊天裡讀取全文 model 的取得規則(支援與否、對話紀錄定位、快取 key 含路徑、LRU)。
@MainActor
@Suite("工具輸出:讀取 model 的快取與可用性")
struct ToolOutputModelsTests {
    static let read: @Sendable (ToolOutputRequest) async throws -> ToolOutputPage = { request in
        ToolOutputPage(text: request.path + request.source, offset: request.offset, nextOffset: nil, totalBytes: 0)
    }

    private func models(supported: Bool = true, capacity: Int = 3) -> ToolOutputModels {
        let models = ToolOutputModels(capacity: capacity)
        models.supported = supported
        return models
    }

    @Test("主機沒宣告 paged_tool_output:不能讀、不建 model(維持摘錄)")
    func unsupportedHostHasNoModel() {
        let models = models(supported: false)
        #expect(!models.canRead(path: "/a.jsonl"))
        #expect(models.model(path: "/a.jsonl", source: "s", read: Self.read) == nil)
    }

    @Test("對話紀錄還沒定位:不能讀、不建 model")
    func unlocatedTranscriptHasNoModel() {
        let models = models()
        #expect(!models.canRead(path: nil))
        #expect(models.model(path: nil, source: "s", read: Self.read) == nil)
    }

    @Test("支援且已定位:可讀")
    func supportedAndLocatedCanRead() {
        #expect(models().canRead(path: "/a.jsonl"))
    }

    @Test("重開同一則輸出沿用同一份 model(已讀進度不丟)")
    func reopenReusesModel() {
        let models = models()
        let first = models.model(path: "/a.jsonl", source: "s", read: Self.read)
        let second = models.model(path: "/a.jsonl", source: "s", read: Self.read)
        #expect(first != nil)
        #expect(first === second)
    }

    @Test("快取 key 含路徑:同 source、不同對話紀錄路徑是不同的 model")
    func keyIncludesPath() {
        let models = models()
        let old = models.model(path: "/old.jsonl", source: "s", read: Self.read)
        let new = models.model(path: "/new.jsonl", source: "s", read: Self.read)
        #expect(old !== new)
    }

    @Test("超過上限淘汰最久沒用的(LRU):存取會刷新,被存取過的不先被淘汰")
    func evictsLeastRecentlyUsed() {
        let models = models(capacity: 3)
        let a = models.model(path: "/p", source: "a", read: Self.read)
        _ = models.model(path: "/p", source: "b", read: Self.read)
        _ = models.model(path: "/p", source: "c", read: Self.read)
        _ = models.model(path: "/p", source: "a", read: Self.read)  // 刷新 a;最久沒用的變成 b
        _ = models.model(path: "/p", source: "d", read: Self.read)  // 淘汰 b
        #expect(models.model(path: "/p", source: "a", read: Self.read) === a)
        #expect(models.cachedCount == 3)
        // b 已被淘汰:再取是新的 model(淘汰後上限仍是 3)。
        let rebuiltB = models.model(path: "/p", source: "b", read: Self.read)
        #expect(rebuiltB != nil)
        #expect(models.cachedCount == 3)
    }

    @Test("canRead 沒有副作用:呼叫再多次也不建立或淘汰 model")
    func canReadHasNoSideEffects() {
        let models = models(capacity: 3)
        let a = models.model(path: "/p", source: "a", read: Self.read)
        for _ in 0..<10 { _ = models.canRead(path: "/p") }
        #expect(models.cachedCount == 1)
        #expect(models.model(path: "/p", source: "a", read: Self.read) === a)
    }

    @Test("model 的讀取帶上路徑與來源")
    func modelReadsWithPathAndSource() async {
        let models = models()
        let model = models.model(path: "/x.jsonl", source: "src", read: Self.read)
        await model?.load()
        #expect(model?.chunks.joined() == "/x.jsonlsrc")
    }
}
