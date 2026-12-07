import Foundation
import PurrdrCore
import PurrdrHTTPS
import PurrdrTestSupport
@testable import PurrdrDemo
import PurrdrSSH
import Synchronization
import Testing

/// Demo 主機走正式程式路徑：herdr client 對它送的是跟真主機一模一樣的指令。
@Suite("Demo 主機")
struct DemoHostTests {
    @Test("讀 snapshot:Demo 主機有「需要你」、工作中、已完成各一個 Agent")
    func snapshotHasAgentsInEveryGroup() async throws {
        let snapshot = try await HerdrClient(channel: DemoHost()).snapshot()

        #expect(snapshot.version == "0.9.5")
        #expect(snapshot.workspaces == [
            Workspace(id: "w1", number: 1, label: "ledger", activeTabID: "w1:t1"),
            Workspace(id: "w2", number: 2, label: "weather-app", activeTabID: "w2:t1"),
            Workspace(id: "w3", number: 3, label: "notes", activeTabID: "w3:t1"),
        ])
        #expect(snapshot.agents == [
            Agent(paneID: "w1:p1", workspaceID: "w1", kind: "claude", status: .done,
                  terminalTitle: "Tidy up the CSV export", workspaceLabel: "ledger", cwd: "/Users/demo/ledger",
                  session: AgentSessionReference(kind: "id", value: "d3m0d3m0-0000-4000-8000-000000000001"), tabID: "w1:t1"),
            Agent(paneID: "w2:p1", workspaceID: "w2", kind: "claude", status: .blocked,
                  terminalTitle: "Cache the hourly forecast", workspaceLabel: "weather-app", cwd: "/Users/demo/weather-app",
                  session: AgentSessionReference(kind: "id", value: "d3m0d3m0-0000-4000-8000-000000000002"), tabID: "w2:t1"),
            Agent(paneID: "w3:p1", workspaceID: "w3", kind: "codex", status: .working,
                  terminalTitle: "Sync notes to Markdown | notes", workspaceLabel: "notes", cwd: "/Users/demo/notes", tabID: "w3:t1"),
        ])
    }

    /// Demo 主機已經裝好主機服務(它的主機服務傳輸就是那一版):加入主機的檢查(#778)不該當成沒裝而要求代裝。
    @Test("加入主機的檢查:Demo 主機回報已安裝、版本與主機服務傳輸相同")
    func hostServiceCheckReportsInstalled() async throws {
        let demo = DemoHost()
        let check = try await HostServiceInstaller(execute: { try await demo.execute($0) }).check()

        #expect(check == .installed(version: DemoHostServiceSession.hostServiceVersion))
        #expect(HostServiceRequirement.isSatisfied(by: DemoHostServiceSession.hostServiceVersion))
    }

    @Test("訂閱事件:Demo 主機接受訂閱，之後保持開著(沒有事件)")
    func subscribeStartsAndStaysOpen() async throws {
        let events = try await HerdrClient(channel: DemoHost()).subscribe(EventSubscription.hostWide)
        var iterator = events.makeAsyncIterator()

        #expect(try await iterator.next() == .subscriptionStarted)
        let next = Task { try await iterator.next() }
        await Task.yield()
        // 串流沒有結束：取消前拿不到下一項。
        next.cancel()
        #expect(try await next.value == nil)
    }

    /// Demo 主機對真正 client 送出的精確指令回應，所以對話畫面走的是正式程式路徑(行為規格 F21)。
    @Test("對話:Demo 的 Claude Code agent 有可讀的對話(文字、工具串、skill、表格)")
    func claudeAgentsHaveTranscripts() async throws {
        let host = DemoHost()
        let snapshot = try await HerdrClient(channel: host).snapshot()
        let demo = DemoConversationReader(host: host)

        for agent in snapshot.agents where agent.kind == "claude" {
            let sessionID = try #require(agent.claudeSessionID)
            let items = Conversation.items(from: try await demo.messages(sessionID: sessionID, cwd: agent.cwd ?? ""))

            #expect(items.contains { if case .user = $0 { true } else { false } })
            #expect(items.contains { if case .toolRun = $0 { true } else { false } })
        }
        let ledger = Conversation.items(from: try await demo.messages(sessionID: "d3m0d3m0-0000-4000-8000-000000000001", cwd: "/Users/demo/ledger"))
        #expect(ledger.contains { if case .skill(let skill) = $0 { skill.name == "tdd" } else { false } })
    }

    // 回歸時(session 不因關閉而結束)不能永遠卡住。
    @Test("對話一直讀不完的情境:定位對話不回應,取消後才結束", .timeLimit(.minutes(1)))
    func pendingTranscriptScenarioNeverAnswers() async throws {
        let demo = DemoConversationReader(host: DemoHost(scenario: .transcriptPending))
        let locating = Task { try await demo.locate(sessionID: "d3m0d3m0-0000-4000-8000-000000000001", cwd: "/Users/demo/ledger") }
        await Task.yield()
        locating.cancel()

        await #expect(throws: (any Error).self) { _ = try await locating.value }
    }

    @Test("在場回報:Demo 主機接受 pane.report_metadata")
    func acceptsPresenceReports() async throws {
        try await HerdrClient(channel: DemoHost()).reportPresence(paneID: "w1:p1", model: "Opus 5.5", seq: 1)
    }

    @Test("送出 prompt:Demo 的閒置 agent 收下，對話接著出現使用者那一則與 agent 的回覆")
    func promptAppendsToDemoTranscript() async throws {
        let host = DemoHost()
        let client = HerdrClient(channel: host)
        let demo = DemoConversationReader(host: host)
        let path = try await demo.locate(sessionID: "d3m0d3m0-0000-4000-8000-000000000001", cwd: "/Users/demo/ledger").path
        let before = try await demo.messages(path: path)

        let outcome = await PromptDelivery(client: client).send("Also add a header row?", to: try #require(try await client.snapshot().agents.first))

        #expect(outcome == .delivered)
        let items = Conversation.items(from: Array(try await demo.messages(path: path).dropFirst(before.count)))
        guard case .user(let bubble) = items.first else {
            Issue.record("第一則應是使用者訊息")
            return
        }
        #expect(bubble.text == "Also add a header row?")
        #expect(items.count == 2)
    }

    /// #489:工具步驟情境，ledger 一開始是長對話，打開聊天後 agent 一次接上 20 個工具步驟(呼叫加結果各一則)。
    @Test("工具步驟：長對話開場，打開聊天後一次接上 20 個工具步驟")
    func toolBurstAppendsTwentyToolSteps() async throws {
        let demo = DemoConversationReader(host: DemoHost(scenario: .toolBurst(after: .zero)))
        let path = try await demo.locate(sessionID: "d3m0d3m0-0000-4000-8000-000000000001", cwd: "/Users/demo/ledger").path
        // 第一次打開聊天開始計時(延遲是零),下一次讀就接上了。
        let opened = try await demo.messages(path: path)
        #expect(opened.count == DemoTranscripts.ledger.messages.count + 300)

        let messages = try await demo.messages(path: path)

        // 預設的 13 則、長對話 150 輪(300 則),再加上接上的 20 組呼叫與結果(40 則)。
        #expect(messages.count == DemoTranscripts.ledger.messages.count + 300 + 40)
        let burst = messages.suffix(40)
        #expect(burst.count { $0.parts.contains { if case .toolCall = $0 { true } else { false } } } == 20)
        #expect(burst.count { $0.parts.contains { if case .toolResult = $0 { true } else { false } } } == 20)
    }

    @Test("圖片：Demo 主機服務收下上傳(分塊)回傳上傳資料夾的路徑;送出帶路徑的 prompt 後對話紀錄像 Claude 一樣記成圖片")
    func uploadAndImagePrompt() async throws {
        let host = DemoHost()
        let name = try #require(HostUploadName("mh1a2b3c-k9x2m4p7.jpg"))
        let service = HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })
        let path = try await service.upload(Data(count: 200_000), named: name)
        #expect(path.hasPrefix("/var/folders/zz/demo/T/purrdr-uploads-501/") && path.hasSuffix(".jpg"))

        let client = HerdrClient(channel: host)
        let demo = DemoConversationReader(host: host)
        let ledgerPath = try await demo.locate(sessionID: "d3m0d3m0-0000-4000-8000-000000000001", cwd: "/Users/demo/ledger").path
        let before = try await demo.messages(path: ledgerPath)
        let prompt = UploadedImages.prompt(text: "What is this?", paths: [path])
        _ = await PromptDelivery(client: client).send(prompt, to: try #require(try await client.snapshot().agents.first))

        guard case .user(let bubble)? = Conversation.items(from: Array(try await demo.messages(path: ledgerPath).dropFirst(before.count))).first else {
            Issue.record("對話應接上使用者訊息")
            return
        }
        #expect(bubble.text == "What is this?")
        #expect(bubble.imageCount == 1)
        #expect(bubble.imagePaths == [path])
    }

    @Test("送出 `!` 指令:Demo 的 Claude 不等待就收下，對話接著出現 shell 交換(輸入與輸出)")
    func shellCommandAppendsShellExchange() async throws {
        let host = DemoHost()
        let client = HerdrClient(channel: host)
        let demo = DemoConversationReader(host: host)
        let path = try await demo.locate(sessionID: "d3m0d3m0-0000-4000-8000-000000000001", cwd: "/Users/demo/ledger").path
        let before = try await demo.messages(path: path)

        let outcome = await PromptDelivery(client: client).send("!ls Sources", to: try #require(try await client.snapshot().agents.first))

        #expect(outcome == .submittedCommand)
        let items = Conversation.items(from: Array(try await demo.messages(path: path).dropFirst(before.count)))
        guard items.count == 1, case .shell(let run) = items[0], case .recorded(let output) = run.output else {
            Issue.record("應該只有一個有輸出的 shell 區塊：\(items)")
            return
        }
        #expect(run.command == "ls Sources")
        #expect(!output.stdout.isEmpty)
    }

    @Test("送出 prompt:Demo 的「需要你」agent 拒絕(agent_blocked),要先回答")
    func blockedDemoAgentNeedsAnswer() async throws {
        let client = HerdrClient(channel: DemoHost())
        let blocked = try #require(try await client.snapshot().agents.first { $0.status == .blocked })

        #expect(await PromptDelivery(client: client).send("Go ahead", to: blocked) == .needsAnswer)
    }

    @Test("中斷:Demo 主機接受按鍵")
    func acceptsKeys() async throws {
        try await HerdrClient(channel: DemoHost()).sendKeys(paneID: "w3:p1", keys: ["esc"])
    }

    /// #44:Demo 的工作中 agent(Codex,`w3:p1`)畫面上有正在寫的散文(即時預覽);停止(一個 Esc)後變完成。
    @Test("工作中:Demo 的 Codex 畫面有即時預覽;停止後變完成、預覽消失;「需要你」的 agent 不會被停止")
    func workingDemoAgentShowsPreviewAndStops() async throws {
        let host = DemoHost()
        let client = HerdrClient(channel: host)
        let screen = try await client.readPane(paneID: "w3:p1")
        #expect(LivePreview.extract(screen: screen) != nil)

        // Demo 停止約 1 秒才完成：確認迴圈要真的等。
        let delivery = PromptDelivery(client: client, sleep: Sleeping.task)
        #expect(await delivery.stop(paneID: "w2:p1") == .needsAnswer)
        #expect(await delivery.stop(paneID: "w3:p1") == .stopped(.done))
        #expect(try await client.snapshot().agents.first { $0.paneID == "w3:p1" }?.status == .done)
        #expect(LivePreview.extract(screen: try await client.readPane(paneID: "w3:p1")) == nil)
        #expect(try await client.snapshot().agents.first { $0.paneID == "w2:p1" }?.status == .blocked)
    }

    /// #220:停止要看得到「停止中」:收到 Esc 後約 1 秒才完成，完成時對訂閱送狀態事件(畫面靠事件更新快照)。
    @Test("停止中:Demo 的工作中 agent 收到 Esc 後約 1 秒才完成，並送出狀態事件")
    func workingDemoAgentStopsAfterAMomentAndNotifies() async throws {
        let stopWait = HeldSleeper()
        let host = DemoHost(sleep: stopWait.sleep)
        let client = HerdrClient(channel: host)
        let events = try await client.subscribe([.agentStatusChanged(paneID: "w3:p1")])
        let statusEvent = Task {
            var iterator = events.makeAsyncIterator()
            _ = try await iterator.next()
            return try await iterator.next()
        }

        try await client.sendKeys(paneID: "w3:p1", keys: ["esc"])
        #expect(try await client.snapshot().agents.first { $0.paneID == "w3:p1" }?.status == .working)
        #expect(await stopWait.waitForRequest() == .seconds(1))

        stopWait.release()
        let giveUp = Task {
            try await Task.sleep(for: .seconds(3))
            statusEvent.cancel()
        }
        let received = try? await statusEvent.value
        #expect(received == .event(name: "pane.agent_status_changed", paneID: "w3:p1"))
        giveUp.cancel()
        #expect(try await client.snapshot().agents.first { $0.paneID == "w3:p1" }?.status == .done)
    }

    /// 聊天畫面靠訂閱事件更新快照：回答提示、觸發提示的 prompt 改了狀態，也要像 herdr 一樣送狀態事件。
    @Test("Demo 的 agent 狀態因回答改變時送出狀態事件", arguments: [
        ("w2:p1", DemoStatusChange.answer),
    ])
    func statusChangesNotifySubscribers(paneID: String, change: DemoStatusChange) async throws {
        let host = DemoHost()
        let client = HerdrClient(channel: host)
        let events = try await client.subscribe([.agentStatusChanged(paneID: paneID)])
        let statusEvent = Task {
            var iterator = events.makeAsyncIterator()
            _ = try await iterator.next()
            return try await iterator.next()
        }

        switch change {
        case .answer: try await client.sendKeys(paneID: paneID, keys: ["1"])
        }

        let giveUp = Task {
            try await Task.sleep(for: .seconds(3))
            statusEvent.cancel()
        }
        let received = try? await statusEvent.value
        #expect(received == .event(name: "pane.agent_status_changed", paneID: paneID))
        giveUp.cancel()
    }

    @Test("不認得的指令像 shell 一樣以 exit 127 結束")
    func unknownCommandExitsWith127() async throws {
        let session = try await DemoHost().execute("nonexistent-tool --flag")
        var events: [ExecOutput] = []
        for try await event in session.output { events.append(event) }

        #expect(events == [.stderr(Data("sh: nonexistent-tool: command not found\n".utf8)), .exit(code: 127)])
    }

    @Test("PTY:Demo 的 shell 會把輸入回顯出來")
    func ptyEchoesInput() async throws {
        let pty = try await DemoHost().openPTY(PTYRequest(columns: 80, rows: 24))
        var iterator = pty.output.makeAsyncIterator()
        let prompt = try await iterator.next()
        try await pty.write(Data("hi".utf8))
        let echo = try await iterator.next()
        await pty.close()

        #expect(prompt == Data("demo@purrdr ~ % ".utf8))
        #expect(echo == Data("hi".utf8))
    }

    // MARK: - Pane 終端機

    static func text(_ event: PaneTerminalEvent?) -> String {
        guard case .frame(let frame) = event else { return "" }
        return String(decoding: frame.bytes, as: UTF8.self)
    }

    @Test("Pane 終端機:Demo 的 Pane 先送一個 full frame 的 prompt,輸入回顯，控制字元以 ^ 表示")
    func paneTerminalEchoes() async throws {
        let connection = try await PaneTerminalClient(channel: DemoHost()).control(target: "w1:p1", columns: 40, rows: 12)
        var events = connection.events.makeAsyncIterator()

        let first = await events.next()
        guard case .frame(let frame) = first else { Issue.record("第一個事件不是 frame:\(String(describing: first))"); return }
        #expect(frame.full && frame.columns == 40 && frame.rows == 12)
        #expect(Self.text(first).contains("demo@purrdr ledger % "))

        try await connection.send(bytes: Data("hi".utf8))
        #expect(Self.text(await events.next()).contains("hi"))
        try await connection.send(bytes: TerminalKey.character("c").bytes(modifiers: .control))
        #expect(Self.text(await events.next()).contains("^C"))
        try await connection.send(bytes: TerminalKey.escape.bytes())
        #expect(Self.text(await events.next()).contains("^["))

        try await connection.send(.resize(columns: 60, rows: 15))
        guard case .frame(let resized) = await events.next() else { Issue.record("resize 後沒有 frame"); return }
        #expect(resized.full && resized.columns == 60 && resized.rows == 15)

        await connection.release()
        var rest: [PaneTerminalEvent] = []
        while let event = await events.next() { rest.append(event) }
        #expect(rest.last == .closed(.detached))
    }

    @Test("Pane 終端機:Demo 的 Pane 有主機端 scrollback,捲動回看先前的輸出，輸入後回到底部")
    func paneTerminalScrollsHostScrollback() async throws {
        let connection = try await PaneTerminalClient(channel: DemoHost()).control(target: "w1:p1", columns: 40, rows: 12)
        var events = connection.events.makeAsyncIterator()
        let first = Self.text(await events.next())
        #expect(first.contains("Wrote export/ledger-2026-11.csv"))
        #expect(!first.contains("Exported row 40 of 60"), "一開始只看得到最後 12 列")

        for _ in 0..<13 {
            try await connection.send(.scroll(.up, column: 0, row: 0))
        }
        // 同尺寸的 resize 一定回一個 full frame:畫出目前的捲動位置，也讓沒捲動時不會一直等。
        try await connection.send(.resize(columns: 40, rows: 12))
        var scrolled = ""
        while case .frame(let frame) = await events.next() {
            scrolled = String(decoding: frame.bytes, as: UTF8.self)
            if frame.full { break }
        }
        #expect(scrolled.contains("Exported row 47 of 60"), "往上捲 13 列要看到先前的輸出:\(scrolled)")
        #expect(!scrolled.contains("Wrote export/ledger-2026-11.csv"), "最後幾列已捲出畫面")

        try await connection.send(bytes: Data("l".utf8))
        let typed = Self.text(await events.next())
        #expect(typed.hasSuffix("demo@purrdr ledger % l"), "輸入把捲動歸位到底部:\(typed)")

        try await connection.send(.scroll(.down, column: 0, row: 0))
        try await connection.send(bytes: Data("s".utf8))
        #expect(Self.text(await events.next()) == "s", "已在底部時往下捲沒有 frame")
        await connection.release()
    }

    @Test("Pane 終端機：不存在的 Pane 回 not found")
    func unknownPaneNotFound() async throws {
        let connection = try await PaneTerminalClient(channel: DemoHost()).control(target: "w9:p9", columns: 40, rows: 12)
        var events: [PaneTerminalEvent] = []
        for await event in connection.events { events.append(event) }
        #expect(events == [.closed(.notFound)])
    }

    /// 行為規格 F21:Demo 的 Claude 聊天有已完成的 subagent 與執行中的 workflow，經聊天通道讀。
    @Test("Demo 的 subagent 與 workflow:卡片、依呼叫 id 找到的 subagent 對話、執行中的 workflow 進度與其中 agent 的對話")
    func demoDelegations() async throws {
        let demo = DemoConversationReader()
        let file = try await demo.locate(sessionID: "d3m0d3m0-0000-4000-8000-000000000002", cwd: "/Users/demo/weather-app")
        let items = Conversation.items(from: try await demo.messages(path: file.path))
        let subagent = try #require(items.lazy.compactMap { item -> SubagentCard? in if case .subagent(let card) = item { card } else { nil } }.first)
        let workflow = try #require(items.lazy.compactMap { item -> WorkflowCard? in if case .workflow(let card) = item { card } else { nil } }.first)
        #expect(subagent.status == .completed)
        #expect(workflow.status == .running)
        #expect(workflow.name == "forecast-audit")

        let folder = ClaudeTranscript.sessionFolder(ofTranscript: file.path)
        let callID = try #require(subagent.callID)
        let reader = TranscriptReader(connection: demo.connection)
        let read = try await reader.subagent(parentTranscript: file.path, callID: callID, agentID: nil, knownChecksum: nil)
        let subagentPath = try #require(read.path)
        #expect(!Conversation.items(from: try await demo.messages(path: subagentPath), showSidechain: true).isEmpty)

        let runID = try #require(workflow.runID)
        guard case .run(let checksum, let run) = try await reader.readWorkflow(sessionFolder: folder, runID: runID, knownChecksum: nil) else {
            Issue.record("執行中應讀到主機解析的進度")
            return
        }
        #expect(run.isRunning)
        #expect(try await reader.readWorkflow(sessionFolder: folder, runID: "wf_demo01", knownChecksum: checksum) == .unchanged)

        let agentPath = try #require(ClaudeTranscript.workflowAgentTranscript(sessionFolder: folder, runID: "wf_demo01", agentID: "aw0demo0000000001"))
        #expect(try await demo.messages(path: agentPath).isEmpty == false)
    }

    @Test("檔案瀏覽:Demo 主機的家目錄與 workspace 資料夾;上傳後出現在清單，同名自動改名")
    func browsesAndUploadsFiles() async throws {
        let demo = DemoHost()
        let service = HTTPSHostConnection(transport: DemoHostServiceTransport(host: demo), deviceToken: { "demo-device-token" })
        let folders = HostFolders(transport: service)
        let listing = HostServiceFolderListing(browser: service)

        let home = try await listing.list(nil)
        #expect(home.path == "/Users/demo")
        #expect(home.entries.map(\.name) == ["ledger", "notes", "weather-app", ".zshrc", "README.md"])
        let ledger = try await listing.list("/Users/demo/ledger")
        #expect(ledger.entries.map(\.name) == ["reports", "export.csv", "ledger.py"])
        await #expect {
            _ = try await listing.list("/Users/demo/missing")
        } throws: { error in
            if case HostFolderError.cannotOpen = error { return true }
            return false
        }

        let uploaded = try await folders.upload(Data("hello".utf8), named: "todo.txt", to: "/Users/demo/notes")
        #expect(uploaded == FolderUploadOutcome(path: "/Users/demo/notes/todo.txt", renamed: false))
        let notes = try await listing.list("/Users/demo/notes")
        #expect(notes.entries.first { $0.name == "todo.txt" }?.size == 5)
        let again = try await folders.upload(Data("again".utf8), named: "todo.txt", to: "/Users/demo/notes")
        #expect(again.renamed && again.path != "/Users/demo/notes/todo.txt")
    }

    @Test("檔案上傳:Demo 主機服務認得 gzip 傳輸,收到傳輸大小的 bytes 就成功,清單顯示原始大小")
    func acceptsGzipUpload() async throws {
        let host = DemoHost()
        let service = HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })

        let outcome = try await service.uploadToFolder(
            FolderUpload(folder: "/Users/demo/notes", name: "build.log", originalSize: 1_000, encoding: .gzip, transferSize: 21),
            payload: Data(count: 21))

        #expect(outcome.path == "/Users/demo/notes/build.log")
        let notes = try await HostServiceFolderListing(browser: service).list("/Users/demo/notes")
        #expect(notes.entries.first { $0.name == "build.log" }?.size == 1_000)
    }

    @Test("登入 Shell:Demo 主機開回顯的 shell")
    func opensLoginShell() async throws {
        let pty = try await DemoHost().openPTY(PTYRequest(columns: 80, rows: 24))
        var iterator = pty.output.makeAsyncIterator()
        #expect(try await iterator.next() == Data("demo@purrdr ~ % ".utf8))
    }
}

/// Demo 情境:Tailscale SSH check mode(UI 測試用)。
@Suite("Demo 主機:Tailscale check mode")
struct DemoHostTailscaleCheckTests {
    @Test("第一個指令先要求驗證，驗證完自動繼續;之後的指令不再要求")
    func checkThenContinue() async throws {
        let prompts = PromptLog()
        let host = DemoHost(scenario: .tailscaleCheck(completesAfter: .milliseconds(200)), tailscaleCheck: prompts.observe)

        _ = try await HerdrClient(channel: host).snapshot()
        _ = try await HerdrClient(channel: host).snapshot()

        #expect(prompts.urls == [DemoHost.tailscaleCheckURL, nil])
    }

    @Test("等待驗證時取消：指令以「已取消」結束")
    func cancelCheck() async throws {
        let prompts = PromptLog()
        let host = DemoHost(scenario: .tailscaleCheck(completesAfter: nil), tailscaleCheck: prompts.observe)

        let pending = Task { try await HerdrClient(channel: host).snapshot() }
        try await prompts.firstPrompt().cancel()

        await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { _ = try await pending.value }
        #expect(prompts.urls == [DemoHost.tailscaleCheckURL, nil])
    }

    @Test("取消後其他功能的請求不再叫出驗證提示,直接回「已取消」(#831)")
    func cancelledCheckDoesNotPromptAgain() async throws {
        let prompts = PromptLog()
        let host = DemoHost(scenario: .tailscaleCheck(completesAfter: nil), tailscaleCheck: prompts.observe)

        let pending = Task { try await HerdrClient(channel: host).snapshot() }
        try await prompts.firstPrompt().cancel()
        await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { _ = try await pending.value }

        // 其他功能接著送請求(預覽、註記、主題…;網路切換或回前景丟掉連線也一樣):直接回「已取消」,不再出現提示。
        // 又出現提示就替它按取消,測試才不會一直等下去。
        let requests: [@Sendable () async throws -> Void] = [
            { _ = try await HerdrClient(channel: host).snapshot() },
            { try await host.ensureReachable() },
            { await host.disconnect(); try await host.ensureReachable() },
        ]
        for request in requests {
            let attempt = Task { try await request() }
            try await Task.sleep(for: .milliseconds(300))
            if let extra = prompts.prompts.dropFirst().compactMap({ $0 }).last { await extra.cancel() }
            await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { try await attempt.value }
        }
        #expect(prompts.urls == [DemoHost.tailscaleCheckURL, nil])
    }

    @Test("經主機服務連線(app 的 Demo 路徑):取消後不再叫出驗證;使用者重試放行後才再要求驗證(#831)")
    func hostServiceConnectionWaitsForUserRetry() async throws {
        let prompts = PromptLog()
        let host = DemoHost(scenario: .tailscaleCheck(completesAfter: nil), tailscaleCheck: prompts.observe)
        let connection = HTTPSHostConnection(transport: DemoHostServiceTransport(host: host), deviceToken: { "demo-device-token" })

        let pending = Task { _ = try await HerdrClient(connection: connection).snapshot() }
        try await prompts.firstPrompt().cancel()
        await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { try await pending.value }
        await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { _ = try await connection.hostServiceVersion() }
        #expect(prompts.urls == [DemoHost.tailscaleCheckURL, nil])

        await HerdrClient(connection: connection).allowTailscaleCheckRetry()
        let retried = Task { _ = try await HerdrClient(connection: connection).snapshot() }
        try await eventually { prompts.prompts.compactMap { $0 }.count == 2 }
        await prompts.prompts.compactMap { $0 }.last?.cancel()
        await #expect(throws: SSHConnectionError.tailscaleCheckCancelled) { try await retried.value }
    }
}

/// 斷網情境的計時從「對話載入完成」(第一次定位對話紀錄)起算，不是從 app 啟動(#371)。
@Suite("Demo 主機:斷網的起算點")
struct DemoHostOfflineStartTests {
    @Test("斷網從第一次定位對話紀錄起算：定位前一直連得上，定位後過了延遲才斷網")
    func offlineCountsFromTranscriptLocate() async throws {
        let host = DemoHost(scenario: .goesOffline(after: .milliseconds(1)))
        _ = try await HerdrClient(channel: host).snapshot()
        try await Task.sleep(for: .milliseconds(100))
        _ = try await HerdrClient(channel: host).snapshot()

        _ = try await DemoConversationReader(host: host).locate(sessionID: "d3m0d3m0-0000-4000-8000-000000000001", cwd: "/Users/demo/ledger")
        try await Task.sleep(for: .milliseconds(100))

        await #expect(throws: SSHConnectionError.timedOut) { _ = try await HerdrClient(channel: host).snapshot() }
    }
}

/// 改變 Demo agent 狀態的動作。
enum DemoStatusChange: Sendable {
    case answer
}

/// 停止的等待：記下要求的時間，測試放行前一直等(不靠真時間，CI 忙時也不會提早完成)。
final class HeldSleeper: Sendable {
    private struct State {
        var requested: Duration?
        var released = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    /// 給 Demo 主機注入的等待。
    var sleep: Sleep {
        { duration in
            await self.hold(duration)
            try Task.checkCancellation()
        }
    }

    /// 放行所有等待(之後的等待立刻結束)。
    func release() {
        let waiters = state.withLock { state in
            state.released = true
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// 等到有人要求等待，回傳要求的時間;逾時回 `nil`。
    func waitForRequest(timeout: Duration = .seconds(30)) async -> Duration? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let requested = state.withLock({ $0.requested }) {
                return requested
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    private func hold(_ duration: Duration) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumesNow = state.withLock { state -> Bool in
                state.requested = duration
                if state.released {
                    return true
                }
                state.waiters.append(continuation)
                return false
            }
            if resumesNow {
                continuation.resume()
            }
        }
    }

    @Test("已送出圖片情境:使用者 prompt 是主機配對後的真實形狀(`[Image #N]` 文字、每張一個 `[Image: source: …]`、最後圖片計數),路徑由來源註記取得(#1077)")
    func sentImagesPromptHasHostPairedShape() throws {
        let first = try #require(DemoTranscripts.sentImages.messages.first)
        let texts: [String] = first.parts.compactMap { part in
            if case .text(let value) = part { return value }
            return nil
        }
        let paths = [DemoHostFileFetcher.sentImagePath, DemoHostFileFetcher.clearedImagePath, DemoHostFileFetcher.secondSentImagePath]
        #expect(texts.first == "Compare these exports.\n\n[Image #1] [Image #2] [Image #3]")
        #expect(Array(texts.dropFirst()) == paths.map { "[Image: source: \($0)]" })
        #expect(first.parts.last == .images(3))
        #expect(!texts.contains { $0.hasPrefix("/") }, "文字裡不該留原始路徑行")
        let items = Conversation.items(from: [first])
        guard case .user(let bubble)? = items.first else { Issue.record("沒有使用者泡泡"); return }
        #expect(bubble.text == "Compare these exports.")
        #expect(bubble.imageCount == 3)
        #expect(bubble.imagePaths == paths)
    }
}
