import Foundation
import PurrdrCore
@testable import PurrdrDemo
import PurrdrHTTPS
import Testing

/// Demo 主機改成主機服務的傳輸 adapter(#775):走與真主機同一份協定，不連網。
@Suite("Demo 主機服務傳輸", .timeLimit(.minutes(1)))
struct DemoHostServiceTransportTests {
    private func makeConnection(host: DemoHost = DemoHost(sleep: { _ in })) -> HTTPSHostConnection {
        HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })
    }

    @Test("握手回報主機服務版本與主機 ID，不唯讀")
    func handshakeReportsDemoHostService() async throws {
        let connection = makeConnection()

        let welcome = try await connection.hostServiceInfo()

        #expect(welcome.protocolVersion == HostServiceProtocol.version)
        #expect(welcome.readOnly == false)
        #expect(welcome.hostId?.isEmpty == false)
    }

    @Test("Agent 列表經協定回三個範例 workspace 與各自狀態")
    func agentListComesOverTheProtocol() async throws {
        let connection = makeConnection()

        let snapshot = try await connection.readSnapshot()

        #expect(snapshot.workspaces.compactMap(\.label) == ["ledger", "weather-app", "notes"])
        let statusByPane = Dictionary(uniqueKeysWithValues: snapshot.agents.map { ($0.paneID, $0.status) })
        #expect(statusByPane["w1:p1"] == .done)
        #expect(statusByPane["w2:p1"] == .blocked)
        #expect(statusByPane["w3:p1"] == .working)
        #expect(snapshot.agents.first { $0.paneID == "w1:p1" }?.sessionID == "d3m0d3m0-0000-4000-8000-000000000001")
    }

    @Test("對 notes 送 Esc 後，事件串流收到它的狀態變更")
    func stoppingNotesPublishesStatusEvent() async throws {
        let connection = makeConnection()
        var events = try await connection.subscribeToEvents([.agentStatusChanged(paneID: "w3:p1")]).makeAsyncIterator()
        #expect(try await events.next() == .subscriptionStarted)

        try await connection.sendKeys(paneID: "w3:p1", keys: ["esc"], expecting: .none)

        #expect(try await events.next() == .event(name: "pane.agent_status_changed", paneID: "w3:p1"))
    }

    @Test("對完成的 agent 送 prompt 成功;對不存在的 pane 丟錯誤")
    func promptDeliveredOrRejected() async throws {
        let connection = makeConnection()

        _ = try await connection.sendPrompt(target: "w1:p1", text: "hello", wait: nil, expecting: .none)

        await #expect(throws: (any Error).self) {
            _ = try await connection.sendPrompt(target: "w9:p9", text: "hello", wait: nil, expecting: .none)
        }
    }

    @Test("協定沒涵蓋的操作照實回報 Demo 不支援，不退回別條路")
    func unsupportedOperationIsReportedHonestly() async throws {
        let connection = makeConnection()

        await #expect(throws: (any Error).self) {
            _ = try await connection.createWorktree(from: "w1", branch: "feature")
        }
    }

    // MARK: - 對話紀錄

    private static let ledgerSessionID = "d3m0d3m0-0000-4000-8000-000000000001"
    private let ledgerLocation = TranscriptLocation(
        locator: .claude, reference: .id("d3m0d3m0-0000-4000-8000-000000000001"), cwd: "/Users/demo/ledger")

    @Test("定位 ledger 的對話紀錄後可讀最後幾行的視窗")
    func locateAndReadWindow() async throws {
        let connection = makeConnection()

        let file = try await connection.locateTranscript(ledgerLocation)
        let chunk = try await connection.readTranscriptWindow(path: file.path, end: file.size, lines: 5, maxBytes: 0)

        #expect(file.path.hasSuffix("\(Self.ledgerSessionID).jsonl"))
        #expect(chunk.lines.count == 5)
        #expect(chunk.end == file.size)
    }

    @Test("定位不存在的 session 回找不到")
    func locateUnknownSessionFails() async throws {
        let connection = makeConnection()
        let unknown = TranscriptLocation(locator: .claude, reference: .id("00000000-0000-4000-8000-0000000000ff"), cwd: "/Users/demo/x")

        await #expect(throws: (any Error).self) { _ = try await connection.locateTranscript(unknown) }
    }

    @Test("追蹤對話紀錄:送出 prompt 後收到接上的行")
    func followReceivesLinesAppendedByPrompt() async throws {
        let connection = makeConnection()
        let file = try await connection.locateTranscript(ledgerLocation)
        var events = await connection.followTranscript(
            path: file.path, from: file.size, pace: TranscriptFollowPace(interval: .seconds(1))).makeAsyncIterator()

        _ = try await connection.sendPrompt(target: "w1:p1", text: "hello demo", wait: nil, expecting: .none)

        guard case .appended(let chunk)? = try await events.next() else {
            Issue.record("沒有收到接上的行")
            return
        }
        #expect(chunk.start == file.size)
        #expect(chunk.lines.contains { $0.contains("hello demo") })
    }

    @Test("列表預覽回 ledger 的對話內容")
    func previewsReturnTranscriptLines() async throws {
        let connection = makeConnection()
        let request = PreviewRequest(key: "w1:p1", sessionID: Self.ledgerSessionID, cwd: "/Users/demo/ledger")

        let bodies = try await connection.readTranscriptPreviews([request])

        #expect(bodies["w1:p1"]?.lines.isEmpty == false)
    }

    @Test("subagent、workflow、委派讀取回範例內容")
    func subagentWorkflowAndDelegationAreServed() async throws {
        let connection = makeConnection()
        let weather = TranscriptLocation(
            locator: .claude, reference: .id("d3m0d3m0-0000-4000-8000-000000000002"), cwd: "/Users/demo/weather-app")
        _ = try await connection.locateTranscript(weather)

        let subagentPath = try await connection.locateSubagent(
            sessionFolder: DemoTranscripts.weatherFolder, callID: DemoTranscripts.subagentCall)
        let workflow = try await connection.readWorkflow(
            sessionFolder: DemoTranscripts.weatherFolder, runID: DemoTranscripts.workflowRun, knownChecksum: nil)
        let delegation = try await connection.readDelegationLines(
            path: subagentPath, callID: DemoTranscripts.subagentCall, agentID: DemoTranscripts.subagentID, knownChecksum: nil)

        #expect(subagentPath.hasSuffix("agent-\(DemoTranscripts.subagentID).jsonl"))
        guard case .journal(_, let journalLines) = workflow else {
            Issue.record("不是 journal:\(workflow)")
            return
        }
        #expect(journalLines.count == DemoTranscripts.journal.count)
        #expect(delegation.lines?.count == 4)
    }

    // MARK: - Pane、終端機

    @Test("pane.read 回 weather-app 等待回答的畫面")
    func paneReadShowsPermissionPrompt() async throws {
        let connection = makeConnection()

        let screen = try await connection.readPaneScreen(paneID: "w2:p1", lines: 40, format: .text)

        #expect(screen.contains("Bash command"))
    }

    @Test("Pane 終端機開啟後先收到完整重繪的 frame")
    func paneTerminalStartsWithFullFrame() async throws {
        let connection = makeConnection()

        let terminal = try await connection.openPaneTerminal(target: "w1:p1", columns: 80, rows: 24, takeover: false)
        var events = terminal.events.makeAsyncIterator()

        guard case .frame(let frame)? = await events.next() else {
            Issue.record("第一個事件不是 frame")
            return
        }
        #expect(frame.full)
        #expect(frame.columns == 80)
    }

    // MARK: - 檔案、git

    @Test("取檔經協定:狀態與內容和 Demo 的 PDF 一致")
    func fileFetchOverProtocol() async throws {
        let connection = makeConnection()
        let target = HostFileTarget(path: DemoHostFileFetcher.reportPath, root: nil)

        let status = try await connection.status(of: target)
        guard case .file(let version, let size) = status else {
            Issue.record("不是檔案:\(status)")
            return
        }
        let data = try await connection.read(target, version: version, offset: 0, length: size)

        #expect(size == DemoDocuments.report.count)
        #expect(data == DemoDocuments.report)
        let missing = try await connection.status(of: HostFileTarget(path: "/Users/demo/ledger/nope.txt", root: nil))
        #expect(missing == .missing)
    }

    @Test("變更頁經協定:ledger 是 repo,其他資料夾不是")
    func gitChangesOverProtocol() async throws {
        let connection = makeConnection()

        let status = try await connection.gitStatus(cwd: "/Users/demo/ledger")
        let diffs = try await connection.gitDiff(cwd: "/Users/demo/ledger", path: nil)

        #expect(status == DemoGitChanges.status)
        #expect(diffs.files.map(\.path) == DemoGitChanges.status.files.map(\.path))
        await #expect(throws: (any Error).self) { _ = try await connection.gitStatus(cwd: "/Users/demo/notes") }
    }
}
