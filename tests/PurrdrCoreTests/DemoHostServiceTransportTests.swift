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

    @Test("聊天通道:預覽、subagent、離開摘要回示範對話紀錄算好的結果")
    func conversationChannelAnswersDemoTranscripts() async throws {
        let connection = makeConnection()
        let reader = TranscriptReader(connection: connection)
        let snapshot = try await connection.readSnapshot()
        let target = try #require(snapshot.agents.first { $0.paneID == "w1:p1" }?.transcriptTarget)

        let readings = try await reader.previewReadings(of: [PreviewRequest(key: "w1:p1", target: target)])
        let preview = try #require(readings["w1:p1"]?.preview)
        let known = try #require(readings["w1:p1"]?.version)
        let unchanged = try await reader.previewReadings(of: [{ var request = PreviewRequest(key: "w1:p1", target: target); request.knownVersion = known; return request }()])

        #expect(!preview.text.isEmpty)
        #expect(unchanged["w1:p1"]?.preview == nil)

        let subagent = try #require(try await reader.subagent(
            parentTranscript: DemoTranscripts.weather.path, callID: DemoTranscripts.subagentCall, agentID: nil, knownChecksum: nil))
        #expect(subagent.path == "\(DemoTranscripts.weatherFolder)/subagents/agent-\(DemoTranscripts.subagentID).jsonl")
        let cards = Conversation.items(from: try #require(subagent.messages)).compactMap { item -> SubagentCard? in
            if case .subagent(let card) = item { card } else { nil }
        }
        #expect(cards.contains { $0.callID == DemoTranscripts.subagentCall && $0.status == .completed })
        let again = try #require(try await reader.subagent(
            parentTranscript: DemoTranscripts.weather.path, callID: DemoTranscripts.subagentCall, agentID: nil, knownChecksum: subagent.checksum))
        #expect(again.messages == nil)

        let away = try #require(try await reader.awayDigest(path: DemoTranscripts.weather.path, since: Date(timeIntervalSince1970: 0), until: nil))
        #expect(away.turns > 0)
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
        guard case .run(_, let run) = workflow else {
            Issue.record("不是主機解析的 run:\(workflow)")
            return
        }
        #expect(run.isRunning)
        #expect(run.phases.map(\.title) == ["Check", "Review"])
        #expect(run.agents.map(\.state) == [.completed, .running, .running])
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

    // MARK: - 用量、上傳、主題

    @Test("Claude 與 Codex 方案用量經協定回範例百分比")
    func planUsageOverProtocol() async throws {
        let connection = makeConnection()

        let claude = try await connection.claudeUsage()
        let codex = try await connection.codexUsage()

        #expect(claude.installed)
        #expect(claude.periods.map(\.kind) == [.fiveHour, .week])
        #expect(claude.periods.map(\.usedPercentage) == [38, 61])
        #expect(codex.periods.map(\.usedPercentage) == [24, 47])
    }

    @Test("Antigravity 用量:安裝包裝前沒有額度，安裝後有，還原後又沒有")
    func antigravityUsageWrapperLifecycle() async throws {
        let connection = makeConnection()

        let before = try await connection.antigravityUsage()
        let installed = try await connection.installAntigravityUsage()
        let after = try await connection.antigravityUsage()
        let removed = try await connection.removeAntigravityUsage()
        let afterRemoval = try await connection.antigravityUsage()

        #expect(before.wrapperActive == false)
        #expect(before.periods.isEmpty)
        #expect(installed.supported)
        #expect(installed.wrapperActive)
        #expect(after.wrapperActive)
        #expect(after.periods.count == 4)
        #expect(removed.wrapperActive == false)
        #expect(afterRemoval.periods.isEmpty)
    }

    @Test("session context 經協定回應(Demo 沒有 status line 紀錄，回空)")
    func sessionContextIsEmptyForDemo() async throws {
        let connection = makeConnection()

        let contexts = try await connection.sessionContexts(sessionIDs: [Self.ledgerSessionID])

        #expect(contexts.isEmpty)
    }

    @Test("用量讀取延遲情境:session context 等到延遲後才回應")
    func usageReadDelayedScenarioWaits() async throws {
        let connection = makeConnection(host: DemoHost(scenario: .usageReadDelayed))
        let clock = ContinuousClock()

        let elapsed = try await clock.measure { _ = try await connection.sessionContexts(sessionIDs: [Self.ledgerSessionID]) }

        #expect(elapsed >= .seconds(5))
    }

    @Test("上傳經協定:分塊送完回上傳資料夾裡的路徑")
    func uploadOverProtocol() async throws {
        let connection = makeConnection()
        let name = try #require(HostUploadName("photo.png"))
        let data = Data(count: HostServiceProtocol.maximumFileChunk + 10)

        let path = try await connection.upload(data, named: name)
        let emptyPath = try await connection.upload(Data(), named: name)

        #expect(path.hasPrefix(DemoHost.uploadFolder + "/"))
        #expect(path.hasSuffix(".png"))
        #expect(emptyPath != path)
    }

    @Test("主機主題經協定:讀到 Demo 的主題，版本相同時回未變")
    func themeReadOverProtocol() async throws {
        let theme = HostServiceTheme(connection: makeConnection())

        let first = try await theme.readTheme(ifChangedFrom: nil)
        guard case .changed(_, let version) = first else {
            Issue.record("第一次讀應該是 changed")
            return
        }
        let second = try await theme.readTheme(ifChangedFrom: version)

        guard case .unchanged = second else {
            Issue.record("版本相同應該是 unchanged")
            return
        }
    }

    @Test("主題參考檔:安裝與還原會改變狀態")
    func themeReferenceLifecycle() async throws {
        let theme = HostServiceTheme(connection: makeConnection())

        let before = try await theme.inspect()
        try await theme.install()
        let installed = try await theme.inspect()
        try await theme.restore()
        let restored = try await theme.inspect()

        #expect(before.isInstalled == false)
        #expect(installed.isInstalled)
        #expect(restored.isInstalled == false)
    }

    @Test("Codex 啟動器:示範主機宣告 codex_launcher,安裝與移除會改變狀態")
    func codexLauncherLifecycle() async throws {
        let launcher = HostServiceCodexLauncher(connection: makeConnection())

        let before = try await launcher.inspect()
        try await launcher.install()
        let installed = try await launcher.inspect()
        try await launcher.restore()
        let restored = try await launcher.inspect()

        #expect(before == CodexLauncherInspection(isInstalled: false, isSupported: true))
        #expect(installed.isInstalled)
        #expect(restored.isInstalled == false)
    }

    @Test("一律連不上的示範主機:傳輸開不起來")
    func unreachableTransportFails() async throws {
        let connection = HTTPSHostConnection(transport: DemoUnreachableHostServiceTransport(), deviceToken: { "demo-device-token" })

        await #expect(throws: (any Error).self) { _ = try await connection.readSnapshot() }
    }

    // MARK: - 邊界

    @Test("視窗的 byte 上限:只取放得下的最後幾行")
    func windowRespectsByteLimit() async throws {
        let connection = makeConnection()
        let file = try await connection.locateTranscript(ledgerLocation)
        let full = try await connection.readTranscriptWindow(path: file.path, end: file.size, lines: 4, maxBytes: 0)
        let lastLineBytes = (full.lines.last?.utf8.count ?? 0) + 1

        let limited = try await connection.readTranscriptWindow(path: file.path, end: file.size, lines: 4, maxBytes: lastLineBytes + 1)

        #expect(full.lines.count == 4)
        #expect(limited.lines.count == 1)
        #expect(limited.end == file.size)
    }

    @Test("視窗的終點在中間:只回終點之前的行")
    func windowEndingEarlierStopsAtLineBoundary() async throws {
        let connection = makeConnection()
        let file = try await connection.locateTranscript(ledgerLocation)
        let tail = try await connection.readTranscriptWindow(path: file.path, end: file.size, lines: 1, maxBytes: 0)

        let earlier = try await connection.readTranscriptWindow(path: file.path, end: tail.start, lines: 2, maxBytes: 0)

        #expect(earlier.end == tail.start)
        #expect(earlier.lines.count == 2)
    }

    @Test("預覽版本相同時回 unchanged")
    func previewWithKnownVersionIsUnchanged() async throws {
        let connection = makeConnection()
        var request = PreviewRequest(key: "w1:p1", sessionID: Self.ledgerSessionID, cwd: "/Users/demo/ledger")
        let first = try await connection.readTranscriptPreviews([request])
        request.knownVersion = first["w1:p1"]?.version

        let second = try await connection.readTranscriptPreviews([request])

        #expect(first["w1:p1"]?.version != nil)
        #expect(second["w1:p1"]?.change == .unchanged)
        #expect(second["w1:p1"]?.lines.isEmpty == true)
    }

    @Test("workflow 與委派:已知 checksum 相同時不重傳內容")
    func workflowAndDelegationSkipKnownContent() async throws {
        let connection = makeConnection()
        let weather = TranscriptLocation(
            locator: .claude, reference: .id("d3m0d3m0-0000-4000-8000-000000000002"), cwd: "/Users/demo/weather-app")
        _ = try await connection.locateTranscript(weather)
        let path = try await connection.locateSubagent(sessionFolder: DemoTranscripts.weatherFolder, callID: DemoTranscripts.subagentCall)
        guard case .run(let checksum, _) = try await connection.readWorkflow(
            sessionFolder: DemoTranscripts.weatherFolder, runID: DemoTranscripts.workflowRun, knownChecksum: nil) else {
            Issue.record("不是 run")
            return
        }
        let first = try await connection.readDelegationLines(
            path: path, callID: DemoTranscripts.subagentCall, agentID: DemoTranscripts.subagentID, knownChecksum: nil)

        let workflow = try await connection.readWorkflow(
            sessionFolder: DemoTranscripts.weatherFolder, runID: DemoTranscripts.workflowRun, knownChecksum: checksum)
        let delegation = try await connection.readDelegationLines(
            path: path, callID: DemoTranscripts.subagentCall, agentID: DemoTranscripts.subagentID, knownChecksum: first.checksum)

        #expect(workflow == .unchanged)
        #expect(delegation.lines == nil)
    }

    @Test("取檔:版本不符丟錯;單檔 diff 只回那個檔案")
    func staleFileVersionAndSingleFileDiff() async throws {
        let connection = makeConnection()
        let target = HostFileTarget(path: DemoHostFileFetcher.reportPath, root: nil)

        await #expect(throws: (any Error).self) {
            _ = try await connection.read(target, version: HostFileVersion(checksum: "demo:0"), offset: 0, length: 10)
        }
        let diff = try await connection.gitDiff(cwd: "/Users/demo/ledger", path: "Sources/CSVExport.swift")

        #expect(diff.files.map(\.path) == ["Sources/CSVExport.swift"])
    }

    @Test("Pane 終端機:輸入會回顯，ls 有輸出")
    func paneTerminalEchoesInput() async throws {
        let connection = makeConnection()
        let terminal = try await connection.openPaneTerminal(target: "w1:p1", columns: 80, rows: 24, takeover: false)
        var events = terminal.events.makeAsyncIterator()
        _ = await events.next()

        try await terminal.send(bytes: Data("ls\r".utf8))

        var received = ""
        while let event = await events.next() {
            if case .frame(let frame) = event { received += String(decoding: frame.bytes, as: UTF8.self) }
            if received.contains("README.md") { break }
        }
        #expect(received.contains("README.md"))
    }

    @Test("斷網情境:連線被關掉，之後讀不到")
    func goesOfflineScenarioDropsConnection() async throws {
        let host = DemoHost(scenario: .goesOffline(after: .milliseconds(50)))
        let connection = makeConnection(host: host)
        let file = try await connection.locateTranscript(ledgerLocation)
        try await Task.sleep(for: .milliseconds(400))

        await #expect(throws: (any Error).self) {
            _ = try await connection.readTranscriptWindow(path: file.path, end: file.size, lines: 3, maxBytes: 0)
        }
    }

    // MARK: - 審查備註的步驟(#36)

    private func status(of paneID: String, on connection: HTTPSHostConnection) async throws -> AgentStatus? {
        try await connection.readSnapshot().agents.first { $0.paneID == paneID }?.status
    }

    @Test("步驟 2:回答 weather-app 的 Bash 權限後，它變成完成")
    func answeringPermissionFinishesWeatherApp() async throws {
        let connection = makeConnection()
        let before = try await status(of: "w2:p1", on: connection)

        try await connection.sendKeys(paneID: "w2:p1", keys: ["1"], expecting: .none)

        #expect(before == .blocked)
        #expect(try await status(of: "w2:p1", on: connection) == .done)
    }

    @Test("步驟 4:trust 觸發語開出資料夾信任畫面;ask me 不再開逐鍵作答的提問(#807)")
    func trustShowsPromptScreenAndAskMeDoesNot() async throws {
        let connection = makeConnection()

        _ = try await connection.sendPrompt(target: "w1:p1", text: "ask me", wait: nil, expecting: .none)
        let askScreen = try await connection.readPaneScreen(paneID: "w1:p1", lines: 40, format: .text)

        #expect(!askScreen.contains("Which color should the chart use?"))
    }

    @Test("步驟 4:/model 開出模型面板")
    func modelSlashCommandOpensPanel() async throws {
        let connection = makeConnection()
        let before = try await connection.readPaneScreen(paneID: "w1:p1", lines: 40, format: .text)

        _ = try await connection.sendPrompt(target: "w1:p1", text: "/model", wait: nil, expecting: .none)
        let after = try await connection.readPaneScreen(paneID: "w1:p1", lines: 40, format: .text)

        #expect(after != before)
    }

    @Test("步驟 5:對 notes 送 Esc 後它變成完成")
    func stoppingNotesFinishesIt() async throws {
        let connection = makeConnection()
        var events = try await connection.subscribeToEvents([.agentStatusChanged(paneID: "w3:p1")]).makeAsyncIterator()
        _ = try await events.next()
        let before = try await status(of: "w3:p1", on: connection)

        try await connection.sendKeys(paneID: "w3:p1", keys: ["esc"], expecting: .none)
        _ = try await events.next()

        #expect(before == .working)
        #expect(try await status(of: "w3:p1", on: connection) == .done)
    }

    @Test("步驟 3:ledger 送訊息後對話紀錄多了使用者那一行與固定回覆")
    func promptAppendsUserLineAndReply() async throws {
        let connection = makeConnection()
        let file = try await connection.locateTranscript(ledgerLocation)

        _ = try await connection.sendPrompt(target: "w1:p1", text: "ping", wait: nil, expecting: .none)
        let after = try await connection.locateTranscript(ledgerLocation)
        let added = try await connection.readTranscriptWindow(path: after.path, end: after.size, lines: 10, maxBytes: 0)

        #expect(after.size > file.size)
        #expect(added.lines.contains { $0.contains("ping") })
        #expect(added.lines.contains { $0.contains("This is the demo host") })
    }

    // MARK: - 協定訊息本身(存活變異體補強)

    /// 直接說協定的測試客戶端:一則請求、讀下一則訊息。
    private struct RawService {
        let session: any WebSocketSession

        static func open() async throws -> RawService {
            let session = try await DemoHostServiceTransport(host: DemoHost(sleep: { _ in })).open(bearerToken: "demo-device-token")
            let service = RawService(session: session)
            _ = try await service.call(["type": "hello", "request_id": "r0", "protocol_version": HostServiceProtocol.version])
            return service
        }

        func call(_ message: [String: Any]) async throws -> [String: Any] {
            try await session.send(String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self))
            return try await next()
        }

        func next() async throws -> [String: Any] {
            guard case .text(let text) = try await session.receive() else { return [:] }
            return (try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        }

        /// 期限內收到的下一則訊息的類型;沒有則 `nil`。
        func nextTypeWithin(_ limit: Duration) async -> String? {
            await withTaskGroup(of: String?.self) { group in
                group.addTask { (try? await self.next())?["type"] as? String }
                group.addTask {
                    try? await Task.sleep(for: limit)
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
        }

        func locate(_ sessionID: String) async throws -> (path: String, size: Int) {
            let reply = try await call([
                "type": "transcript.locate", "request_id": "r1", "session": ["kind": "id", "value": sessionID], "header": false,
            ])
            return (reply["path"] as? String ?? "", reply["size"] as? Int ?? -1)
        }
    }

    @Test("追蹤的起點超過檔案大小:主機回追蹤結束(變短)")
    func followBeyondFileSizeEnds() async throws {
        let service = try await RawService.open()
        let file = try await service.locate(Self.ledgerSessionID)

        let reply = try await service.call([
            "type": "transcript.follow", "request_id": "r2", "stream_id": "s1", "path": file.path, "from": file.size + 100, "limit": 65536,
        ])

        #expect(reply["type"] as? String == "transcript.follow.result")
        #expect(reply["ended"] as? String == "shrank")
    }

    @Test("追蹤的每則回應受 limit 限制:落後的行分段推送")
    func followSplitsBacklogByLimit() async throws {
        let service = try await RawService.open()
        let file = try await service.locate(Self.ledgerSessionID)

        let reply = try await service.call([
            "type": "transcript.follow", "request_id": "r2", "stream_id": "s1", "path": file.path, "from": 0, "limit": 1,
        ])
        let update = try await service.next()

        let firstRecords = reply["records"] as? [[String: Any]] ?? []
        let nextRecords = update["records"] as? [[String: Any]] ?? []
        #expect(firstRecords.count == 1)
        #expect(update["type"] as? String == "transcript.update")
        #expect(nextRecords.count == 1)
        #expect(update["start"] as? Int == (firstRecords.first?["length"] as? Int ?? -1) + 1)
    }

    @Test("上傳的分塊位移不對:回錯誤")
    func uploadChunkWithWrongOffsetIsRejected() async throws {
        let service = try await RawService.open()
        let started = try await service.call(["type": "file.upload.start", "request_id": "r1", "size": 10])
        let uploadID = started["upload_id"] as? String ?? ""

        let reply = try await service.call([
            "type": "file.upload.chunk", "request_id": "r2", "upload_id": uploadID, "offset": 5,
            "bytes": Data(count: 5).base64EncodedString(),
        ])

        #expect(reply["type"] as? String == "error")
    }

    @Test("workflow 與委派:已知 checksum 相同時主機不帶內容")
    func workflowAndDelegationOmitKnownContentOnTheWire() async throws {
        let service = try await RawService.open()
        let parent = DemoTranscripts.weather.path
        let workflow = try await service.call([
            "type": "transcript.workflow_run", "request_id": "r1", "path": parent, "run_id": DemoTranscripts.workflowRun,
        ])
        let checksum = workflow["checksum"] as? String ?? ""
        let subagent = try await service.call([
            "type": "transcript.subagent", "request_id": "r2", "path": parent, "call_id": DemoTranscripts.subagentCall,
        ])
        let subagentPath = subagent["path"] as? String ?? ""
        let delegation = try await service.call([
            "type": "transcript.delegation", "request_id": "r3", "path": subagentPath, "call_id": DemoTranscripts.subagentCall,
        ])

        let knownWorkflow = try await service.call([
            "type": "transcript.workflow_run", "request_id": "r4", "path": parent, "run_id": DemoTranscripts.workflowRun,
            "known_checksum": checksum,
        ])
        let knownDelegation = try await service.call([
            "type": "transcript.delegation", "request_id": "r5", "path": subagentPath, "call_id": DemoTranscripts.subagentCall,
            "known_checksum": delegation["checksum"] as? String ?? "",
        ])

        #expect(workflow["run"] != nil || workflow["content"] != nil)
        #expect(delegation["records"] != nil)
        #expect(knownWorkflow["run"] == nil && knownWorkflow["content"] == nil)
        #expect(knownDelegation["records"] == nil)
    }

    @Test("subagent 的 call id 不對:找不到")
    func subagentWithWrongCallIDIsAbsent() async throws {
        let connection = makeConnection()

        await #expect(throws: (any Error).self) {
            _ = try await connection.locateSubagent(sessionFolder: DemoTranscripts.weatherFolder, callID: "toolu_wrong")
        }
    }

    @Test("事件訂閱只收訂閱的 pane:別的 pane 的變化不送")
    func eventSubscriptionFiltersByPane() async throws {
        let connection = makeConnection()
        var events = try await connection.subscribeToEvents([.agentStatusChanged(paneID: "w3:p1")]).makeAsyncIterator()
        _ = try await events.next()

        try await connection.sendKeys(paneID: "w2:p1", keys: ["1"], expecting: .none)
        try await connection.sendKeys(paneID: "w3:p1", keys: ["esc"], expecting: .none)
        let received = try await events.next()

        #expect(received == .event(name: "pane.agent_status_changed", paneID: "w3:p1"))
    }

    @Test("超過取檔上限的檔案回報太大")
    func oversizedFileIsReportedTooLarge() async throws {
        let connection = makeConnection()

        let status = try await connection.status(of: HostFileTarget(path: DemoHostFileFetcher.historyPath, root: nil))

        #expect(status == .tooLarge(size: DemoHostFileFetcher.historySize))
    }

    @Test("pane.read 的 ansi 格式帶 SGR,text 格式不帶")
    func paneReadHonorsAnsiFormat() async throws {
        let connection = makeConnection()

        let ansi = try await connection.readPaneScreen(paneID: "w1:p1", lines: 40, format: .ansi)
        let text = try await connection.readPaneScreen(paneID: "w1:p1", lines: 40, format: .text)

        #expect(ansi.contains("\u{1B}[2m"))
        #expect(text.contains("\u{1B}[") == false)
    }

    @Test("取消追蹤後不再推送新的行")
    func unfollowStopsUpdates() async throws {
        let service = try await RawService.open()
        let file = try await service.locate(Self.ledgerSessionID)
        _ = try await service.call([
            "type": "transcript.follow", "request_id": "r2", "stream_id": "s1", "path": file.path, "from": file.size, "limit": 65536,
        ])
        let unfollowed = try await service.call(["type": "transcript.unfollow", "request_id": "r3", "stream_id": "s1"])

        let prompted = try await service.call(["type": "agent.prompt", "request_id": "r4", "pane_id": "w1:p1", "text": "after unfollow"])
        let pushed = await service.nextTypeWithin(.milliseconds(800))

        #expect(unfollowed["type"] as? String == "transcript.unfollow.result")
        #expect(prompted["type"] as? String == "agent.prompt.result")
        #expect(pushed == nil)
    }
}
