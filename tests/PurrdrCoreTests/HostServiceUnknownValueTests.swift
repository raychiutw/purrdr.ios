import Foundation
import PurrdrCore
@testable import PurrdrHTTPS
@testable import PurrdrSSH
import Testing

/// 主機服務協定的列舉多了 `.unrecognized`(purrdr.host#135):新版主機送出舊 app 不認得的值時，
/// app 端要保留資訊、不崩潰、不讓東西消失(ADR-0018)。
@Suite("主機服務協定的未知列舉值")
struct HostServiceUnknownValueTests {
    private static let cwd = "/Users/demo/Projects/garden-journal"

    private static func connection(_ service: FakeHostService) -> HTTPSHostConnection {
        HTTPSHostConnection(address: service.address, deviceToken: { "token-ok" })
    }

    @Test("未知的變更種類:HTTPS 的 git.status 仍列出檔案")
    func unrecognizedChangeKindStaysListedOverHTTPS() throws {
        let json = #"{"type":"git.status.result","request_id":"r1","branch":"main","files":[{"path":"a.txt","change":"conflicted"},{"path":"b.txt","change":"added"}]}"#
        guard case .gitStatusResult(let result) = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: Data(json.utf8)) else {
            Issue.record("不是 git.status.result")
            return
        }

        let files = result.files.map { GitChange(path: $0.path, kind: $0.change) }

        #expect(files == [GitChange(path: "a.txt", kind: .unrecognized), GitChange(path: "b.txt", kind: .added)])
    }

    @Test("未知的 diff 省略原因:仍回報這個檔案被省略")
    func unrecognizedDiffOmissionIsKept() throws {
        let json = #"{"type":"git.diff.result","request_id":"r1","files":[{"path":"a.txt","change":"modified","omitted":"encrypted"}],"truncated":false}"#
        guard case .gitDiffResult(let result) = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: Data(json.utf8)) else {
            Issue.record("不是 git.diff.result")
            return
        }

        #expect(result.files.map(\.omitted) == [.unrecognized])
    }

    @Test("未知的 Agent 狀態:列表照樣出現，狀態是 unknown")
    func unrecognizedAgentStatusBecomesUnknown() throws {
        let json = #"{"type":"agents.list.result","request_id":"r1","workspaces":[{"workspace_id":"w1","label":"garden"}],"agents":[{"pane_id":"w1:p1","workspace_id":"w1","tab_id":"w1:t1","agent":"claude","status":"hibernating"}]}"#
        guard case .agentsListResult(let result) = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: Data(json.utf8)) else {
            Issue.record("不是 agents.list.result")
            return
        }

        let snapshot = HTTPSHostConnection.snapshot(from: result, version: "0.0.0")

        #expect(snapshot.agents.map(\.paneID) == ["w1:p1"])
        #expect(snapshot.agents.map(\.status) == [.unknown])
    }

    private static func panesResult(activity: String?) throws -> HostServiceProtocol.AgentsListResult {
        let field = activity.map { #","shell_activity":"\#($0)""# } ?? ""
        let json = #"{"type":"agents.list.result","request_id":"r1","workspaces":[{"workspace_id":"w1","label":"garden"}],"tabs":[{"tab_id":"w1:t1","workspace_id":"w1","label":"1"}],"panes":[{"pane_id":"w1:p1","workspace_id":"w1","tab_id":"w1:t1","focused":true,"agent_status":"unknown"\#(field)}],"agents":[]}"#
        guard case .agentsListResult(let result) = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: Data(json.utf8)) else {
            throw HostServiceError.unexpectedResponse
        }
        return result
    }

    @Test("shell_activity:主機宣告能力時 idle／working 進 Pane;省略與不認得的值是 nil")
    func shellActivityWithFeature() throws {
        func activity(_ value: String?) throws -> ShellActivity? {
            try HTTPSHostConnection.snapshot(from: Self.panesResult(activity: value), version: "0.0.0", shellActivityEnabled: true).panes.first?.shellActivity
        }

        #expect(try activity("idle") == .idle)
        #expect(try activity("working") == .working)
        #expect(try activity(nil) == nil)
        #expect(try activity("napping") == nil)
    }

    @Test("shell_activity:主機沒宣告能力時完全忽略(舊主機不受影響)")
    func shellActivityWithoutFeatureIsIgnored() throws {
        let snapshot = HTTPSHostConnection.snapshot(from: try Self.panesResult(activity: "working"), version: "0.0.0", shellActivityEnabled: false)

        #expect(snapshot.panes.map(\.shellActivity) == [nil])
    }

    private static func panesResult(activity: String?) throws -> HostServiceProtocol.AgentsListResult {
        let field = activity.map { ",\"shell_activity\":\"\($0)\"" } ?? ""
        let json = "{\"type\":\"agents.list.result\",\"request_id\":\"r1\",\"workspaces\":[{\"workspace_id\":\"w1\",\"label\":\"garden\"}],"
            + "\"tabs\":[{\"tab_id\":\"w1:t1\",\"workspace_id\":\"w1\",\"label\":\"1\"}],"
            + "\"panes\":[{\"pane_id\":\"w1:p1\",\"workspace_id\":\"w1\",\"tab_id\":\"w1:t1\",\"focused\":true,\"agent_status\":\"unknown\"\(field)}],\"agents\":[]}"
        let message = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: Data(json.utf8))
        guard case .agentsListResult(let result) = message else { throw HostServiceError.unexpectedResponse }
        return result
    }

    @Test("shell_activity:主機宣告能力時 idle／working 進 Pane;省略與不認得的值是 nil")
    func shellActivityWithFeature() throws {
        func activity(_ value: String?) throws -> ShellActivity? {
            let result = try Self.panesResult(activity: value)
            return HTTPSHostConnection.snapshot(from: result, version: "0.0.0", shellActivityEnabled: true).panes.first?.shellActivity
        }

        #expect(try activity("idle") == .idle)
        #expect(try activity("working") == .working)
        #expect(try activity(nil) == nil)
        #expect(try activity("napping") == nil)
    }

    @Test("shell_activity:主機沒宣告能力時完全忽略(舊主機不受影響)")
    func shellActivityWithoutFeatureIsIgnored() throws {
        let result = try Self.panesResult(activity: "working")
        let snapshot = HTTPSHostConnection.snapshot(from: result, version: "0.0.0", shellActivityEnabled: false)

        #expect(snapshot.panes.map(\.shellActivity) == [nil])
    }

    @Test("未知的檔案狀態:取檔當成讀不到")
    func unrecognizedFileStatusReadsAsUnreadable() {
        #expect(HTTPSHostConnection.unavailableStatus(.unrecognized, size: nil) == .unreadable)
    }

    @Test("未知的追蹤結束原因:不讓讀取失敗，改讀視窗，下一次重新追蹤")
    func unrecognizedTranscriptEndIsHandledLikeTooFarBehind() async throws {
        let path = "/Users/demo/.claude/projects/p/s.jsonl"
        let service = try await FakeHostService.start(.init(transcriptReplies: [
            "transcript.follow": #"{"type":"transcript.follow.result","size":900000,"start":100,"records":[],"ended":"rotated"}"#,
        ]))
        defer { Task { await service.stop() } }
        let reader = TranscriptReader(connection: Self.connection(service))

        let tail = try await reader.tail(path: path, from: 100)
        _ = try await reader.tail(path: path, from: 100)

        #expect(tail == .tooFarBehind(size: 900_000))
        #expect(service.messages(ofType: "transcript.follow").count == 2)
    }

    @Test("未知的錯誤碼:保留主機的原文")
    func unrecognizedErrorCodeKeepsHostMessage() throws {
        let json = #"{"type":"error","code":"quota_exceeded","message":"配額已滿"}"#
        guard case .errorMessage(let error) = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: Data(json.utf8)) else {
            Issue.record("不是 error")
            return
        }

        let mapped = HTTPSHostConnection.error(for: error)

        #expect(mapped as? HerdrError == .herdr(code: "unrecognized", message: "配額已滿"))
    }

    @Test("未知的終端機結束原因:當成終端機已關閉，不重新連線")
    func unrecognizedPaneTerminalEndingClosesTheTerminal() throws {
        let json = #"{"type":"pane.terminal.closed","stream_id":"r4","ending":"evicted","reason":"detached"}"#
        let message = try JSONDecoder().decode(HostServiceProtocol.ServerMessage.self, from: Data(json.utf8))

        let event = try #require(PaneTerminalStreamEvent.make(message))

        guard case .closed = event else {
            Issue.record("應為 closed,實際是 \(event)")
            return
        }
    }
}
