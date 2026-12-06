import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
import Testing

/// #901:`conversation.tool_output` 經 HTTPS(`paged_tool_output` 旗標才送)。
@Suite("HTTPS 工具輸出分頁", .timeLimit(.minutes(1)))
struct HTTPSToolOutputTests {
    static let path = "/Users/demo/.claude/projects/-Users-demo-p/00000000-0000-0000-0000-000000000001.jsonl"

    private static func connection(over service: InMemoryHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: service, deviceToken: { "token-ok" }, appVersion: "9.9.9")
    }

    @Test("送 conversation.tool_output:路徑、來源、offset 與 max_bytes 原樣帶上,回一頁")
    func roundTrip() async throws {
        let service = InMemoryHostService(features: ["conversation_channel", "paged_tool_output"]) { message in
            guard case .conversationToolOutput(let request) = message else { return [] }
            return [.conversationToolOutputResult(.init(requestId: request.requestId, text: "abc", offset: 5, nextOffset: 8, totalBytes: 20))]
        }
        let page = try await Self.connection(over: service).readToolOutput(ToolOutputRequest(path: Self.path, source: "v1.opaque", offset: 5, maxBytes: 1024))
        #expect(page.text == "abc")
        #expect(page.nextOffset == 8)
        #expect(page.totalBytes == 20)
        guard case .conversationToolOutput(let request) = service.requests.last else { Issue.record("預期送出 conversation.tool_output"); return }
        #expect(request.path == Self.path)
        #expect(request.source == "v1.opaque")
        #expect(request.offset == 5)
        #expect(request.maxBytes == 1024)
    }

    @Test("單頁上限夾到 1 MiB")
    func clampsPageSize() async throws {
        let service = InMemoryHostService(features: ["conversation_channel", "paged_tool_output"]) { message in
            guard case .conversationToolOutput(let request) = message else { return [] }
            return [.conversationToolOutputResult(.init(requestId: request.requestId, text: "", offset: 0, totalBytes: 0))]
        }
        _ = try await Self.connection(over: service).readToolOutput(ToolOutputRequest(path: Self.path, source: "s", offset: 0, maxBytes: 10 << 20))
        guard case .conversationToolOutput(let request) = service.requests.last else { Issue.record("沒有請求"); return }
        #expect(request.maxBytes == 1 << 20)
    }

    @Test("主機沒宣告 paged_tool_output:不送請求,丟錯")
    func missingFlagDoesNotSend() async {
        let service = InMemoryHostService(features: ["conversation_channel"]) { _ in [] }
        await #expect(throws: (any Error).self) {
            _ = try await Self.connection(over: service).readToolOutput(ToolOutputRequest(path: Self.path, source: "s", offset: 0, maxBytes: 1024))
        }
        let sent = service.requests.contains { if case .conversationToolOutput = $0 { true } else { false } }
        #expect(!sent)
    }

    @Test("supportsPagedToolOutput:只看 welcome 的旗標")
    func supportReflectsFlag() async {
        let with = InMemoryHostService(features: ["conversation_channel", "paged_tool_output"]) { _ in [] }
        let without = InMemoryHostService(features: ["conversation_channel"]) { _ in [] }
        #expect(await Self.connection(over: with).supportsPagedToolOutput())
        #expect(!(await Self.connection(over: without).supportsPagedToolOutput()))
    }

    @Test("ToolOutputPage.slice:依 UTF-8 bytes 切,頁界不切在字元中間,offset 落在字元中間回 nil")
    func sliceRespectsCharacterBoundaries() {
        let text = "ab中cd"  // a b [中=3 bytes] c d
        let first = ToolOutputPage.slice(of: text, offset: 0, maxBytes: 4)
        #expect(first?.text == "ab")
        #expect(first?.nextOffset == 2)
        #expect(first?.totalBytes == 7)
        #expect(ToolOutputPage.slice(of: text, offset: 3, maxBytes: 4) == nil)
        let last = ToolOutputPage.slice(of: text, offset: 2, maxBytes: 100)
        #expect(last?.text == "中cd")
        #expect(last?.nextOffset == nil)
    }
}
