import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// #901:工具輸出全文的分頁讀取狀態機(分頁、進度、記憶體上限、失敗重試、取消)。
@MainActor
@Suite("工具輸出:分頁讀取", .timeLimit(.minutes(1)))
struct ToolOutputModelTests {
    /// 依 bytes 切頁的假主機:全文每個字元 1 byte(ASCII)。
    final class Host: @unchecked Sendable {
        let full: String
        var requests: [(offset: Int, maxBytes: Int)] = []
        var failOnce: [Int: any Error] = [:]
        var gate: AsyncStream<Void>.Continuation?

        init(_ full: String) { self.full = full }

        func page(offset: Int, maxBytes: Int) async throws -> ToolOutputPage {
            requests.append((offset, maxBytes))
            if let error = failOnce.removeValue(forKey: offset) { throw error }
            let bytes = Array(full.utf8)
            let end = min(offset + maxBytes, bytes.count)
            return ToolOutputPage(
                text: String(decoding: bytes[offset..<end], as: UTF8.self), offset: offset,
                nextOffset: end < bytes.count ? end : nil, totalBytes: bytes.count)
        }
    }

    struct Boom: Error {}

    private func model(_ host: Host, pageBytes: Int = 10, limit: Int = 1 << 20) -> ToolOutputModel {
        ToolOutputModel(pageBytes: pageBytes, memoryLimitBytes: limit) { offset, maxBytes in try await host.page(offset: offset, maxBytes: maxBytes) }
    }

    @Test("多頁依序載入:offset 接上一頁的 next_offset,拼回完整內容")
    func loadsAllPagesInOrder() async {
        let host = Host(String(repeating: "0123456789\n", count: 5))
        let model = model(host)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.chunks.joined() == host.full)
        #expect(host.requests.map(\.offset) == [0, 10, 20, 30, 40, 50])
        #expect(model.loadedBytes == 55)
        #expect(model.totalBytes == 55)
    }

    @Test("尚未載入時沒有請求(展開才請求)")
    func idleSendsNothing() {
        let host = Host("abc")
        let model = model(host)
        #expect(model.phase == .idle)
        #expect(host.requests.isEmpty)
    }

    @Test("超過記憶體上限就停下,保留已載入的部分並標示")
    func stopsAtMemoryLimit() async {
        let host = Host(String(repeating: "x", count: 100))
        let model = model(host, pageBytes: 10, limit: 30)
        await model.load()
        #expect(model.phase == .limited)
        #expect(model.loadedBytes == 30)
        #expect(model.totalBytes == 100)
        #expect(host.requests.count == 3)
    }

    @Test("失敗:保留已載入的頁,重試從失敗的 offset 繼續")
    func failureThenRetryResumes() async {
        let host = Host(String(repeating: "y", count: 40))
        host.failOnce[20] = Boom()
        let model = model(host)
        await model.load()
        guard case .failed = model.phase else { Issue.record("預期失敗"); return }
        #expect(model.loadedBytes == 20)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.chunks.joined() == host.full)
        #expect(host.requests.map(\.offset) == [0, 10, 20, 20, 30])
    }

    @Test("取消:停止請求,回到 idle,已載入的保留")
    func cancelStopsLoading() async {
        let host = Host(String(repeating: "z", count: 1000))
        let model = model(host)
        let task = Task { await model.load() }
        task.cancel()
        await task.value
        #expect(model.phase == .idle)
        #expect(host.requests.count < 100)
    }

    @Test("空輸出:直接完成")
    func emptyOutput() async {
        let host = Host("")
        let model = model(host)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.chunks.joined().isEmpty)
    }

    @Test("已載入完就不再請求")
    func loadedDoesNotReload() async {
        let host = Host("abc")
        let model = model(host)
        await model.load()
        await model.load()
        #expect(host.requests.count == 1)
    }
}
