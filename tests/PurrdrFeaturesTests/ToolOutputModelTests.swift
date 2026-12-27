import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import Testing

/// #901:工具輸出全文的分頁讀取狀態機(分頁、進度、記憶體上限、失敗重試、取消)。
@MainActor
@Suite("工具輸出:分頁讀取")
struct ToolOutputModelTests {
    /// 依 bytes 切頁的假主機:全文每個字元 1 byte(ASCII)。
    final class Host: @unchecked Sendable {
        let full: String
        var requests: [(offset: Int, maxBytes: Int)] = []
        var failOnce: [Int: any Error] = [:]
        var onRequest: (@Sendable (Int) -> Void)?

        init(_ full: String) { self.full = full }

        /// 當次回應的覆寫(模擬主機不照規矩回)。
        var override: (@Sendable (ToolOutputPage) -> ToolOutputPage)?

        func page(offset: Int, maxBytes: Int) async throws -> ToolOutputPage {
            requests.append((offset, maxBytes))
            onRequest?(requests.count)
            if let error = failOnce.removeValue(forKey: offset) { throw error }
            guard let page = ToolOutputPage.slice(of: full, offset: offset, maxBytes: maxBytes) else { throw Boom() }
            return override?(page) ?? page
        }
    }

    final class TaskBox: @unchecked Sendable { var task: Task<Void, Never>? }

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
        host.failOnce[20] = Boom()  // index:exempt 字典的鍵,不是陣列下標
        let model = model(host)
        await model.load()
        guard case .failed = model.phase else { Issue.record("預期失敗"); return }
        #expect(model.loadedBytes == 20)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.chunks.joined() == host.full)
        #expect(host.requests.map(\.offset) == [0, 10, 20, 20, 30])
    }

    @Test("取消(讀到第三頁時):停止請求、回到 idle、前兩頁保留,再讀從第三頁繼續且不重複")
    func cancelMidwayThenResume() async {
        let host = Host(String(repeating: "z", count: 100))
        let model = model(host)
        let box = TaskBox()
        host.onRequest = { count in if count == 3 { box.task?.cancel() } }
        box.task = Task { await model.load() }
        await box.task?.value
        #expect(model.phase == .idle)
        #expect(host.requests.map(\.offset) == [0, 10, 20])
        #expect(model.loadedBytes == 20)
        host.onRequest = nil
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.chunks.joined() == host.full)
        #expect(host.requests.map(\.offset) == [0, 10, 20, 20, 30, 40, 50, 60, 70, 80, 90])
    }

    @Test("頁沒有前進(next_offset 不大於 offset):失敗,這一頁不加進內容,修好後重試不重複")
    func noProgressDoesNotAppend() async {
        let host = Host(String(repeating: "q", count: 30))
        host.override = { page in
            page.offset == 10 ? ToolOutputPage(text: page.text, offset: page.offset, nextOffset: page.offset, totalBytes: page.totalBytes) : page
        }
        let model = model(host)
        await model.load()
        guard case .failed(let problem) = model.phase else { Issue.record("預期失敗"); return }
        #expect(problem.descriptor.code == "noProgress")
        #expect(model.loadedBytes == 10, "沒前進的那一頁不該算進去")
        host.override = nil
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.chunks.joined() == host.full, "重試不該重複一段文字")
    }

    @Test("頁的 offset 不是請求的:失敗、不加進內容")
    func outOfOrderPageIsRejected() async {
        let host = Host(String(repeating: "q", count: 30))
        host.override = { page in
            page.offset == 10 ? ToolOutputPage(text: "zzzzzzzzzz", offset: 99, nextOffset: 20, totalBytes: page.totalBytes) : page
        }
        let model = model(host)
        await model.load()
        guard case .failed(let problem) = model.phase else { Issue.record("預期失敗"); return }
        #expect(problem.descriptor.code == "outOfOrder")
        #expect(model.loadedBytes == 10)
    }

    @Test("長輸出(500 行)依 100 行一塊切,拼回原文")
    func longOutputIsChunked() async {
        let text = (1...500).map { "line \($0)" }.joined(separator: "\n") + "\n"
        let host = Host(text)
        let model = model(host, pageBytes: 1000)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.chunks.count == 5)
        #expect(model.chunks.joined() == text)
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
