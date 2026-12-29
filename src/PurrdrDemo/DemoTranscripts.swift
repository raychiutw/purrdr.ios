import Foundation
import PurrdrCore
import PurrdrSSH

/// Demo 主機上 Claude Code agent 的對話(行為規格 F21)。
///
/// 內容是自己寫的範例,**直接是已解析的訊息**(`TranscriptMessage`),不再經過任何對話紀錄解析器——
/// 解析在主機服務(ADR-0024、#819),Demo 扮演主機時也只送算好的訊息(`conversation.*`,見 `DemoConversationWire`)。
enum DemoTranscripts {
    struct Session {
        let sessionID: String
        let cwd: String
        let paneID: String
        let messages: [TranscriptMessage]
        /// 主機算好的 header 中繼資料(模型、effort、context);Demo 的內容固定,所以也是固定值。
        var metadata = DemoTranscripts.claudeMetadata
        /// Antigravity 的對話(位置規則與 Claude Code 不同,#446)。
        var isAntigravity = false

        var path: String {
            isAntigravity
                ? "/Users/demo/.gemini/antigravity-cli/brain/\(sessionID)/.system_generated/logs/transcript.jsonl"
                : "/Users/demo/.claude/projects/\(ClaudeTranscript.projectFolder(forCWD: cwd))/\(sessionID).jsonl"
        }

        /// 加上送出 prompt 後接在後面的訊息。
        func appending(_ extra: [TranscriptMessage]) -> Session {
            var session = Session(
                sessionID: sessionID, cwd: cwd, paneID: paneID, messages: messages + extra, metadata: metadata, isAntigravity: isAntigravity)
            if isAntigravity, !extra.isEmpty { session.metadata.contextTokens = DemoAntigravity.contextAfterReply }
            return session
        }
    }

    /// Claude Code 示範對話的 header:模型、effort 與最後一則回覆的 context token(輸入加快取)。
    static let claudeMetadata = TranscriptMetadata(model: "claude-opus-5-5", contextTokens: 19_203, effort: "medium")

    static let sessions = [ledger, weather]

    /// 其他對話來源(Orca)的示範對話(#1601):沒有 herdr 的 Pane 與 Tab,只能用主機給的參照讀。
    static let orcaReference = "demo-orca-1"
    static let orca = Session(
        sessionID: "d3m0d3m0-0000-4000-8000-000000000009", cwd: "/Users/demo/garden", paneID: "orca:demo-1",
        messages: [
            user("d3m0-o-01", "2026-11-16T07:10:00.000Z", "Sort the seed list by sowing month and drop duplicates."),
            assistantText("d3m0-o-02", "2026-11-16T07:11:00.000Z", "Done. The seed list is sorted by sowing month and two duplicate entries are gone."),
            mail("d3m0-o-03", "2026-11-16T07:12:00.000Z", .sent, [("Review Bot", "Check the seed list", "Please confirm that no duplicate entries are left.")]),
            mail("d3m0-o-04", "2026-11-16T07:13:00.000Z", .received, [
                ("Review Bot", "Review finished", "No duplicate entries are left."),
                ("Docs Bot", "Notes updated", "The planting notes now list the sowing months."),
            ]),
            assistantText("d3m0-o-05", "2026-11-16T07:14:00.000Z", "Both checks are back and the list is ready."),
            mail("d3m0-o-06", "2026-11-16T07:15:00.000Z", .received, [(nil, "Heads-up", "Nothing else is waiting on you.")]),
            TranscriptMessage(id: "d3m0-o-07", role: .assistant, date: at("2026-11-16T07:16:00.000Z"), parts: [.quiet]),
        ])

    /// 示範對話裡主機建議的下一句(#1728)。
    static let orcaSuggestion = "Add the harvest months too."

    /// 群組成員的示範對話(#1698):送出的訊息整個群組都看得到。
    static let groupReference = "demo-orca-3"
    static let groupName = "Garden Crew"
    static let groupMember = Session(
        sessionID: "d3m0d3m0-0000-4000-8000-000000000010", cwd: "/Users/demo/garden", paneID: "orca:demo-3",
        messages: [
            user("d3m0-g-01", "2026-11-16T07:20:00.000Z", "Who is watering the beds this week?"),
            assistantText("d3m0-g-02", "2026-11-16T07:21:00.000Z", "I have Monday and Thursday. The other days are still open."),
        ])

    /// 只有終端機的來源 Agent(讀不了對話)。`orcaTerminalSize` 是它在電腦上的欄列數,比手機寬。
    static let orcaTerminalPaneID = "orca:demo-2"
    static let orcaTerminalSize = (columns: 132, rows: 30)
    static let orcaTerminalScreen = [
        "~/garden $ ./plan-beds.sh --all",
        "",
        "BED   CROP              SOW         TRANSPLANT  HARVEST     SPACING  NOTES",
        "----  ----------------  ----------  ----------  ----------  -------  ------------------------------------------------",
        "A1    Sweet basil       2026-03-02  2026-05-04  2026-07-10  25 cm    Keep the soil moist and pinch the flower buds.",
        "A2    Cherry tomato     2026-02-16  2026-05-11  2026-07-20  50 cm    Stake early; water at the base, not the leaves.",
        "B1    Snap pea          2026-03-09  -           2026-06-01  8 cm     Sow direct. Add netting before the vines lean.",
        "B2    Butterhead salad  2026-03-23  2026-04-20  2026-06-08  30 cm    Sow again every three weeks for a steady supply.",
        "",
        "4 beds planned.",
        "~/garden $ ",
    ].joined(separator: "\r\n")

    // MARK: - 範例內容

    static let ledger = Session(
        sessionID: "d3m0d3m0-0000-4000-8000-000000000001", cwd: "/Users/demo/ledger", paneID: "w1:p1",
        messages: [
            user("d3m0-l-01", "2026-11-16T09:00:00.000Z", "Tidy up the CSV export: dates first, and escape commas in notes."),
            assistantText("d3m0-l-02", "2026-11-16T09:00:04.000Z", "I'll start by running the export tests to see where we are."),
            call("d3m0-l-03", "2026-11-16T09:00:05.000Z", id: "toolu_demo_01", name: "Bash", input: "swift test --filter CSVExportTests"),
            toolResult("d3m0-l-04", "2026-11-16T09:00:09.000Z", id: "toolu_demo_01", text: "Test run with 6 tests passed after 0.18 seconds."),
            skill("d3m0-l-05", "2026-11-16T09:00:10.000Z", "tdd"),
            toolResult("d3m0-l-06", "2026-11-16T09:00:10.500Z", id: "toolu_demo_02", text: "Launching skill: tdd"),
            call("d3m0-l-07", "2026-11-16T09:00:12.000Z", id: "toolu_demo_03", name: "Read", input: "/Users/demo/ledger/Sources/Ledger/CSVExport.swift", path: "/Users/demo/ledger/Sources/Ledger/CSVExport.swift"),
            toolResult("d3m0-l-08", "2026-11-16T09:00:12.200Z", id: "toolu_demo_03", text: "static let columns = [\"amount\", \"date\", \"note\"]"),
            call("d3m0-l-09", "2026-11-16T09:00:20.000Z", id: "toolu_demo_04", name: "Edit",
                 input: "/Users/demo/ledger/Sources/Ledger/CSVExport.swift", path: "/Users/demo/ledger/Sources/Ledger/CSVExport.swift"),
            toolResult("d3m0-l-10", "2026-11-16T09:00:20.300Z", id: "toolu_demo_04", text: "The file has been updated."),
            call("d3m0-l-11", "2026-11-16T09:00:22.000Z", id: "toolu_demo_05", name: "Bash", input: "swift test --filter CSVExportTests"),
            toolResult("d3m0-l-12", "2026-11-16T09:00:26.000Z", id: "toolu_demo_05", text: "Test run with 7 tests passed after 0.21 seconds."),
            assistantText("d3m0-l-13", "2026-11-16T09:00:30.000Z", """
            Done. The export now writes **date, amount, note**, and notes with commas are quoted.

            All 7 tests pass, including the new `testQuotesCommas`.

            | Column | Type | Example |
            |:--|:--|--:|
            | date | `String` | 2026-11-16 |
            | amount | `Decimal` | 12.50 |
            | note | `String` | "coffee, beans" |

            ```swift
            static let columns = ["date", "amount", "note"]
            ```

            Quoting follows [RFC 4180](https://www.rfc-editor.org/rfc/rfc4180); local notes are in [the README](file:///Users/demo/ledger/README.md).
            """),
        ]
    )

    /// 檔案情境(`DemoHost.Scenario.agentFiles`)的 ledger 對話：同一個 session,內容換成寫檔、讀圖、提到主機路徑的一段。
    /// 卡片依序排在使用者那一則之後;圖片在最下面(開啟時就在畫面內，縮圖自動載入)。
    static let agentFiles = Session(
        sessionID: ledger.sessionID, cwd: ledger.cwd, paneID: ledger.paneID,
        messages: [
            user("d3m0-f-01", "2026-11-16T10:00:00.000Z", "Put dates first, add quoting tests, export the full history, and check the preview."),
            call("d3m0-f-02", "2026-11-16T10:00:02.000Z", id: "toolu_files_01", name: "Edit",
                 input: DemoHostFileFetcher.exportPath, path: DemoHostFileFetcher.exportPath),
            // 寫檔(#224):Edit 與 Write 的結果帶 `toolUseResult`(形狀照 #223 錄製的 Claude Code 2.1.328),聊天顯示檔案卡片。
            toolResult("d3m0-f-03", "2026-11-16T10:00:02.300Z", id: "toolu_files_01",
                       text: "The file \(DemoHostFileFetcher.exportPath) has been updated successfully.", files: [
                AgentFileReference(origin: .edited, path: DemoHostFileFetcher.exportPath, snapshot: .edit(AgentFileEdit(
                    hunks: [AgentFileHunk(oldStart: 3, oldLines: 3, newStart: 3, newLines: 3, lines: [
                        " enum CSVExport {", "-    static let columns = [\"amount\", \"date\", \"note\"]",
                        "+    static let columns = [\"date\", \"amount\", \"note\"]", " ",
                    ])],
                    addedLines: 1, removedLines: 1))),
            ]),
            call("d3m0-f-04", "2026-11-16T10:00:03.000Z", id: "toolu_files_02", name: "Write", input: DemoHostFileFetcher.quotingTestsPath, path: DemoHostFileFetcher.quotingTestsPath),
            toolResult("d3m0-f-05", "2026-11-16T10:00:03.200Z", id: "toolu_files_02",
                       text: "File created successfully at: \(DemoHostFileFetcher.quotingTestsPath)", files: [created(DemoHostFileFetcher.quotingTestsPath, quotingTests)]),
            // 點開檔案(#228):寫了匯出檔的開頭再附加全部紀錄(超過 25 MiB),寫了草稿又刪掉(主機上已沒有)。
            call("d3m0-f-06", "2026-11-16T10:00:04.000Z", id: "toolu_files_03", name: "Write", input: DemoHostFileFetcher.historyPath, path: DemoHostFileFetcher.historyPath),
            toolResult("d3m0-f-07", "2026-11-16T10:00:04.200Z", id: "toolu_files_03",
                       text: "File created successfully at: \(DemoHostFileFetcher.historyPath)", files: [created(DemoHostFileFetcher.historyPath, historyHeader)]),
            call("d3m0-f-08", "2026-11-16T10:00:04.300Z", id: "toolu_files_04", name: "Write", input: DemoHostFileFetcher.draftPath, path: DemoHostFileFetcher.draftPath),
            toolResult("d3m0-f-09", "2026-11-16T10:00:04.400Z", id: "toolu_files_04",
                       text: "File created successfully at: \(DemoHostFileFetcher.draftPath)", files: [created(DemoHostFileFetcher.draftPath, historyHeader)]),
            // 檔案縮圖(#427):PDF 報告的卡片自動顯示第一頁縮圖(內容由 `DemoHostFileFetcher` 提供)。
            call("d3m0-f-09a", "2026-11-16T10:00:04.500Z", id: "toolu_files_04a", name: "Write",
                 input: DemoHostFileFetcher.reportPath, path: DemoHostFileFetcher.reportPath),
            toolResult("d3m0-f-09b", "2026-11-16T10:00:04.600Z", id: "toolu_files_04a",
                       text: "File created successfully at: \(DemoHostFileFetcher.reportPath)", files: [created(DemoHostFileFetcher.reportPath, "%PDF-1.4")]),
            call("d3m0-f-10", "2026-11-16T10:00:05.000Z", id: "toolu_files_05", name: "Bash",
                 input: "swift run ledger export --all --skip-header >> exports/history.csv && rm exports/draft.csv"),
            toolResult("d3m0-f-11", "2026-11-16T10:00:07.000Z", id: "toolu_files_05", text: "Exported 412,880 rows."),
            // 圖片縮圖(#225):Read 圖片的結果帶 `toolUseResult.type == image`(形狀照 #223 錄製;圖片資料像主機剝圖後一樣是空的)。
            // 預覽圖自動載入縮圖，掃描檔超過 8 MiB 等點擊;內容由 `DemoHostFileFetcher` 提供。
            call("d3m0-f-12", "2026-11-16T10:00:08.000Z", id: "toolu_files_06", name: "Read", input: DemoHostFileFetcher.previewPath, path: DemoHostFileFetcher.previewPath),
            imageResult("d3m0-f-13", "2026-11-16T10:00:08.200Z", id: "toolu_files_06", size: DemoImages.previewSize),
            call("d3m0-f-14", "2026-11-16T10:00:08.300Z", id: "toolu_files_07", name: "Read", input: DemoHostFileFetcher.scanPath, path: DemoHostFileFetcher.scanPath),
            imageResult("d3m0-f-15", "2026-11-16T10:00:08.500Z", id: "toolu_files_07", size: DemoImages.scanSize),
            // 訊息內主機路徑(#229)。
            assistantText("d3m0-f-16", "2026-11-16T10:00:10.000Z", """
            The report is at `\(DemoHostFileFetcher.reportPath)` and the preview at \(DemoHostFileFetcher.previewPath).
            """),
        ]
    )

    /// 工具輸出被截斷的情境(`DemoHost.Scenario.longToolOutput`,#901)的 ledger 對話:一個 Bash 的輸出只留開頭摘錄,
    /// 帶來源給 `conversation.tool_output` 讀全文(內容見 `DemoToolOutput`)。
    static let longToolOutput = Session(
        sessionID: ledger.sessionID, cwd: ledger.cwd, paneID: ledger.paneID,
        messages: [
            user("d3m0-o-01", "2026-11-16T10:00:00.000Z", "Run the full build and show me the log."),
            call("d3m0-o-02", "2026-11-16T10:00:02.000Z", id: "toolu_output_01", name: "Bash", input: "swift build 2>&1"),
            TranscriptMessage(
                id: "d3m0-o-03", role: .user, date: at("2026-11-16T10:00:09.000Z"),
                parts: [.toolResult(callID: "toolu_output_01", text: DemoToolOutput.excerpt, isError: false, source: DemoToolOutput.source)]),
            assistantText("d3m0-o-04", "2026-11-16T10:00:10.000Z", "The build finished."),
        ]
    )

    /// 已送出圖片情境(`DemoHost.Scenario.sentImages`,#428)的 ledger 對話:使用者送出三張上傳圖(兩張還在主機、一張已被清掉)。
    static let sentImages = Session(
        sessionID: ledger.sessionID, cwd: ledger.cwd, paneID: ledger.paneID,
        messages: [
            userPrompt("d3m0-s-01", "2026-11-16T10:00:00.000Z", UploadedImages.prompt(
                text: "Compare these exports.",
                paths: [DemoHostFileFetcher.sentImagePath, DemoHostFileFetcher.clearedImagePath, DemoHostFileFetcher.secondSentImagePath])),
            assistantText("d3m0-s-02", "2026-11-16T10:00:06.000Z", "The first export has the date column first; the second image is no longer readable."),
            userPrompt("d3m0-s-03", "2026-11-16T10:01:00.000Z", UploadedImages.prompt(
                text: "And these files.",
                paths: [DemoHostFileFetcher.sentFilePath, DemoHostFileFetcher.clearedFilePath])),
            assistantText("d3m0-s-04", "2026-11-16T10:01:05.000Z", "Got the budget; the archive is gone from the host."),
        ]
    )

    /// ledger 的 agent 新建的測試檔(寫檔情境)。
    static let quotingTests = """
    import Testing
    @testable import Ledger

    @Test func notesWithCommasAreQuoted() {
        let row = CSVExport.row(date: "2026-11-16", amount: 12.5, note: "coffee, beans")
        #expect(row == "2026-11-16,12.50,\"coffee, beans\"")
    }

    @Test func datesComeFirst() {
        #expect(CSVExport.columns.first == "date")
    }
    """

    /// ledger 匯出檔的開頭(點開檔案情境)。
    static let historyHeader = """
    date,amount,note
    2026-11-14,4.20,coffee
    2026-11-15,12.50,"coffee, beans"

    """

    /// ledger 的 CSVExport.swift(Demo 主機上修改後的內容)。
    static let exportSource = """
    import Foundation

    enum CSVExport {
        static let columns = ["date", "amount", "note"]

        static func row(date: String, amount: Decimal, note: String) -> String {
            [date, String(format: "%.2f", NSDecimalNumber(decimal: amount).doubleValue), quoted(note)].joined(separator: ",")
        }

        static func quoted(_ field: String) -> String {
            field.contains(",") ? "\\"\\(field)\\"" : field
        }
    }

    """

    static let weather = Session(
        sessionID: "d3m0d3m0-0000-4000-8000-000000000002", cwd: "/Users/demo/weather-app", paneID: "w2:p1",
        messages: [
            user("d3m0-w-01", "2026-11-16T08:40:00.000Z", "Cache the hourly forecast so the widget doesn't refetch every time."),
            assistantText("d3m0-w-02", "2026-11-16T08:40:06.000Z", "I'll add a small on-disk cache keyed by location and hour."),
            call("d3m0-w-03", "2026-11-16T08:40:08.000Z", id: "toolu_demo_11", name: "Grep", input: "fetchHourly"),
            toolResult("d3m0-w-04", "2026-11-16T08:40:08.400Z", id: "toolu_demo_11", text: "Sources/Forecast/ForecastClient.swift:31"),
            // MCP 工具:顯示名稱由主機算好(Demo 扮演主機,直接寫死),app 不拆 `mcp__<server>__<tool>`。
            call("d3m0-w-04m", "2026-11-16T08:40:08.600Z", id: "toolu_demo_mcp", name: "mcp__weather__get_forecast", input: "Seattle",
                 displayName: "weather get_forecast"),
            toolResult("d3m0-w-04n", "2026-11-16T08:40:08.800Z", id: "toolu_demo_mcp", text: "Rain until 6 PM"),
            delegate("d3m0-w-04a", "2026-11-16T08:40:09.000Z", DelegationCall(
                kind: .subagent, callID: subagentCall, title: "Check how the widget refreshes", agentType: "Explore", model: "sonnet", modelDisplay: "sonnet")),
            toolResult("d3m0-w-04b", "2026-11-16T08:41:15.000Z", id: subagentCall, text: """
            [Subagent hand-back] The text below is the final report of a subagent this session delegated to. The report follows:
              The widget's timeline asks for a new entry every 15 minutes.
              Each entry calls `ForecastClient.fetchHourly()`, so a cache keyed by hour saves three of every four calls.
            agentId: \(subagentID) (use SendMessage with to: '\(subagentID)' to continue this agent)
            <usage>subagent_tokens: 21500
            tool_uses: 6
            duration_ms: 66000</usage>
            """, delegation: DelegationResult(
                outcome: .completed, agentID: subagentID, tokens: 21500, toolUses: 6, durationMs: 66000,
                report: "The widget's timeline asks for a new entry every 15 minutes.\nEach entry calls `ForecastClient.fetchHourly()`, so a cache keyed by hour saves three of every four calls.")),
            delegate("d3m0-w-04c", "2026-11-16T08:41:20.000Z", DelegationCall(
                kind: .workflow, callID: "toolu_demo_14", title: "forecast-audit",
                detail: "Check the cache, then review the widget copy", isBackground: true)),
            toolResult("d3m0-w-04d", "2026-11-16T08:41:20.200Z", id: "toolu_demo_14", text: "Workflow launched in the background.\nRun ID: \(workflowRun)\nYou will be notified when it finishes.",
                       delegation: DelegationResult(outcome: .workflowLaunched, runID: workflowRun)),
            call("d3m0-w-05", "2026-11-16T08:40:15.000Z", id: "toolu_demo_12", name: "Write",
                 input: "/Users/demo/weather-app/Sources/Forecast/ForecastCache.swift",
                 path: "/Users/demo/weather-app/Sources/Forecast/ForecastCache.swift"),
            assistantText("d3m0-w-06", "2026-11-16T08:40:16.000Z", "I need permission to create `ForecastCache.swift`."),
        ]
    )

    // MARK: - 送出 prompt

    /// Orca 的示範對話收到訊息後接上的兩則。
    static func orcaReply(to prompt: String, number: Int, at date: Date) -> [TranscriptMessage] {
        [
            userPrompt("d3m0-o-\(number)-u", date, prompt),
            assistantText("d3m0-o-\(number)-a", date.addingTimeInterval(2), "This is the demo host, so nothing actually ran. Press Stop to end this turn."),
        ]
    }

    /// 新建出來的聊天收到訊息後接上的兩則。
    static func createdReply(to prompt: String, number: Int, at date: Date) -> [TranscriptMessage] {
        [
            userPrompt("d3m0-n-\(number)-u", date, prompt),
            assistantText("d3m0-n-\(number)-a", date.addingTimeInterval(2), "This is the demo host, so nothing actually ran."),
        ]
    }

    /// 群組成員的示範對話收到訊息後接上的兩則。
    static func groupReply(to prompt: String, number: Int, at date: Date) -> [TranscriptMessage] {
        [
            userPrompt("d3m0-g-\(number)-u", date, prompt),
            assistantText("d3m0-g-\(number)-a", date.addingTimeInterval(2), "This is the demo host, so the group didn’t actually get this."),
        ]
    }

    /// Demo 的 agent 收到 prompt 時接在對話後面的兩則訊息：使用者那一則與固定的回覆。
    static func reply(
        to prompt: String, number: Int, at date: Date, previewColors: DemoPreviewColors? = nil
    ) -> [TranscriptMessage] {
        if prompt.hasPrefix("!") {
            // Shell `!` 指令(F5.9):輸入與輸出是連續兩則。
            let command = String(prompt.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            let input = command.isEmpty ? [] : [TranscriptMessage(
                id: "d3m0-p-\(number)-i", role: .user, date: date, parts: [.shellInput(command)])]
            return input + [TranscriptMessage(
                id: "d3m0-p-\(number)-o", role: .system, date: date.addingTimeInterval(1), parts: [.shellOutput(ShellOutput(
                    stdout: "demo: this is the demo host, so the command did not run.\nOn your own computer, its output would appear here.",
                    stderr: ""))])]
        }
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "show preview" {
            return [
                userPrompt("d3m0-p-\(number)-u", date, prompt),
                assistantText("d3m0-p-\(number)-a", date.addingTimeInterval(2), previewReply(previewColors)),
            ]
        }
        return [
            userPrompt("d3m0-p-\(number)-u", date, prompt),
            assistantText("d3m0-p-\(number)-a", date.addingTimeInterval(2), """
            This is the demo host, so nothing actually ran. On your own computer, the agent would pick up your message \
            and its reply would appear here.
            """),
        ]
    }

    /// 「show preview」的回覆(#785):展示聊天的表格、上色、數學式、Mermaid 與 HTML 預覽。
    /// Demo 不連網路,HTML 範例不引用任何外部資源。品牌色由 composition root 注入(可攜的 Demo 不依賴 `PurrdrDesign`)。
    static func previewReply(_ colors: DemoPreviewColors?) -> String {
        let style = colors.map {
            " b { color: \($0.light) } @media (prefers-color-scheme: dark) { b { color: \($0.dark) } }"
        } ?? ""
        return #"""
    Here is a sample of what a chat can show.

    | Column | Rows |
    |---|---:|
    | date | 128 |
    | note | 97 |

    ```swift
    func total(_ amounts: [Int]) -> Int {
        amounts.reduce(0, +) // cents
    }
    ```

    The monthly total is $$\sum_{i=1}^{n} a_i$$

    ```mermaid
    graph LR
        Ledger --> Export --> Spreadsheet
    ```

    ```html
    <!doctype html>
    <style>body { font: 17px -apple-system; padding: 16px }\#(style)</style>
    <h2>Export summary</h2>
    <p><b>128</b> rows exported.</p>
    ```
    """#
    }

    /// 大量輸出(`-demoLargeOutputOnPrompt`,#130):agent 一口氣讀了 160 份記錄檔，一次寫出 321 則訊息
    /// (超過開啟視窗的 300 則)。最後一則是收尾的文字。
    /// `run` 區分同一個對話裡的多次大量輸出(每次的 id 不同)。
    static func largeOutput(run: Int = 0, at date: Date) -> [TranscriptMessage] {
        var messages: [TranscriptMessage] = []
        for number in 1...160 {
            let id = "toolu_demo_log_\(run)_\(number)"
            messages.append(call("d3m0-log-\(run)-\(number)-c", date, id: id, name: "Read",
                                 input: "/Users/demo/ledger/logs/export-\(number).log", path: "/Users/demo/ledger/logs/export-\(number).log"))
            messages.append(toolResult("d3m0-log-\(run)-\(number)-r", date, id: id,
                                       text: String(repeating: "2026-11-16 09:01:00 export row \(number) ok\n", count: 12)))
        }
        messages.append(assistantText("d3m0-log-\(run)-done", date, largeOutputSummary))
        return messages
    }

    /// 工具步驟(`-demoToolBurst`,#489):agent 連續做 20 個 Read,每個步驟一則呼叫、一則結果。
    /// 一次提問:呼叫與帶結構化結果的工具結果。
    static func answeredQuestion(_ result: QuestionResult, id: String, at date: Date) -> [TranscriptMessage] {
        [
            call("\(id)-call", date, id: id, name: "AskUserQuestion", input: result.answers.first?.question ?? ""),
            TranscriptMessage(
                id: "\(id)-result", role: .user, date: date,
                parts: [.toolResult(callID: id, text: "", isError: false, source: nil, question: result, delegation: nil)]),
        ]
    }

    static func toolBurst(at date: Date) -> [TranscriptMessage] {
        (1...20).flatMap { number in
            let id = "toolu_demo_burst_\(number)"
            return [
                call("d3m0-burst-\(number)-c", date, id: id, name: "Read",
                     input: "/Users/demo/ledger/logs/export-\(number).log", path: "/Users/demo/ledger/logs/export-\(number).log"),
                toolResult("d3m0-burst-\(number)-r", date, id: id, text: "2026-11-16 09:01:00 export row \(number) ok\n"),
            ]
        }
    }

    /// 長對話(`-demoLargeOutputOnPrompt`):150 輪你來我往的文字訊息，畫面上有很多高的列。
    static func longChat(at date: Date) -> [TranscriptMessage] {
        let paragraph = "The export keeps dates first and quotes notes that contain commas, so spreadsheets open them cleanly."
        return (1...150).flatMap { number in
            [
                user("d3m0-chat-\(number)-u", date, "Question \(number): is row \(number) of the export correct?"),
                assistantText("d3m0-chat-\(number)-a", date, "Row \(number) looks right.\n\n" + Array(repeating: paragraph, count: 3).joined(separator: "\n\n")),
            ]
        }
    }

    static let largeOutputSummary = "I read all 160 export logs; every row exported cleanly."

    // MARK: - Subagent 與 workflow(行為規格 F21:已完成的 subagent、執行中的 workflow)

    static let subagentCall = "toolu_demo_13"
    static let subagentID = "ad3m0000000000001"
    static let workflowRun = "wf_demo01"
    static let workflowAgentID = "aw0demo0000000001"

    static var weatherFolder: String { String(weather.path.dropLast(".jsonl".count)) }

    /// 唯讀的附屬對話：subagent 的對話與 workflow 裡 agent 的對話。
    static var sideFiles: [(path: String, messages: [TranscriptMessage])] {
        [
            ("\(weatherFolder)/subagents/agent-\(subagentID).jsonl", [
                user("d3m0-s-01", "2026-11-16T08:40:09.100Z", "Find where the widget asks for a new forecast and how often.").sidechain,
                call("d3m0-s-02", "2026-11-16T08:40:12.000Z", id: "toolu_demo_s1", name: "Grep", input: "TimelineProvider").sidechain,
                toolResult("d3m0-s-03", "2026-11-16T08:40:12.300Z", id: "toolu_demo_s1", text: "Widget/ForecastTimeline.swift:12").sidechain,
                assistantText("d3m0-s-04", "2026-11-16T08:41:14.000Z", "The timeline refreshes every 15 minutes and fetches each time.").sidechain,
            ]),
            ("\(weatherFolder)/subagents/workflows/\(workflowRun)/agent-\(workflowAgentID).jsonl", [
                user("d3m0-f-01", "2026-11-16T08:41:21.000Z", "Check that cached forecasts expire after an hour.").sidechain,
                assistantText("d3m0-f-02", "2026-11-16T08:41:40.000Z", "Entries older than an hour are dropped on read.").sidechain,
            ]),
        ]
    }

    static let workflowChecksum = "2718281828 412"

    /// 主機解析 journal 後的進度(與 `journal` 的行一致)。
    static let workflowProgress = HostServiceProtocol.WorkflowRun(
        isRunning: true,
        phases: [
            .init(title: "Check", agents: [
                .init(
                    agentId: "aw0demo0000000001", label: "cache expiry", state: .completed,
                    resultPreview: "Entries older than an hour are dropped on read."),
                .init(agentId: "aw0demo0000000002", label: "offline mode", state: .running),
            ]),
            .init(title: "Review", agents: [.init(agentId: "aw0demo0000000003", label: "widget copy", state: .running)]),
        ],
        logs: [])

    // MARK: - 訊息

    private static func at(_ stamp: String) -> Date? { TranscriptJSON.date(stamp) }

    private static func user(_ id: String, _ stamp: String, _ text: String) -> TranscriptMessage {
        user(id, at(stamp), text)
    }

    private static func user(_ id: String, _ date: Date?, _ text: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .user, date: date, parts: [.text(text)])
    }

    /// 送出的 prompt。Demo 主機扮演主機:收到的 prompt 裡上傳資料夾底下的路徑行,在這裡(主機端)整理成訊息的上傳清單
    /// (`uploads`:使用者打的字、圖片張數、依序不重複的圖片與檔案),app 只讀清單、不比對文字(spec #1401)。
    private static func userPrompt(_ id: String, _ stamp: String, _ prompt: String) -> TranscriptMessage {
        userPrompt(id, at(stamp), prompt)
    }

    private static func userPrompt(_ id: String, _ date: Date?, _ prompt: String) -> TranscriptMessage {
        var kept: [Substring] = []
        var items: [UploadList.Item] = []
        for line in prompt.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if isUploadPath(trimmed) {
                let item = UploadList.Item(kind: UploadedImages.hasImageExtension(trimmed) ? .image : .file, path: trimmed)
                if !items.contains(item) { items.append(item) }
            } else {
                kept.append(line)
            }
        }
        guard !items.isEmpty else { return user(id, date, prompt) }
        let text = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let imageCount = items.filter { $0.kind == .image }.count
        var parts: [TranscriptPart] = [.text(prompt)]
        if imageCount > 0 { parts.append(.images(imageCount)) }
        return TranscriptMessage(
            id: id, role: .user, date: date, parts: parts,
            uploads: UploadList(state: .found, text: text, imageCount: imageCount, items: items))
    }

    private static func isUploadPath(_ line: String) -> Bool {
        guard HostPathSyntax.isAbsolute(line), HostPathSyntax.isWindowsDrivePath(line) || !line.contains(" ") else { return false }
        let components = HostPathSyntax.components(line)
        guard components.count >= 3 else { return false }
        return UploadedImages.isUploadFolderName(components[components.count - 2])
    }

    private static func mail(
        _ id: String, _ stamp: String, _ direction: AgentMessages.Direction, _ items: [(String?, String, String)]
    ) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .system, date: at(stamp), parts: [.agentMessages(AgentMessages(
            direction: direction, items: items.map { AgentMail(name: $0.0, subject: $0.1, body: $0.2) }))])
    }

    private static func assistantText(_ id: String, _ stamp: String, _ text: String) -> TranscriptMessage {
        assistantText(id, at(stamp), text)
    }

    private static func assistantText(_ id: String, _ date: Date?, _ text: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .assistant, date: date, parts: [.text(text)])
    }

    private static func call(_ id: String, _ stamp: String, id callID: String, name: String, input: String, path: String? = nil, displayName: String? = nil) -> TranscriptMessage {
        call(id, at(stamp), id: callID, name: name, input: input, path: path, displayName: displayName)
    }

    private static func call(_ id: String, _ date: Date?, id callID: String, name: String, input: String, path: String? = nil, displayName: String? = nil) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .assistant, date: date, parts: [.toolCall(id: callID, name: name, input: input, path: path, displayName: displayName)])
    }

    private static func skill(_ id: String, _ stamp: String, _ name: String) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .assistant, date: at(stamp), parts: [.skill(name: name)])
    }

    private static func delegate(_ id: String, _ stamp: String, _ call: DelegationCall) -> TranscriptMessage {
        TranscriptMessage(id: id, role: .assistant, date: at(stamp), parts: [.delegation(call)])
    }

    private static func toolResult(_ id: String, _ stamp: String, id callID: String, text: String, files: [AgentFileReference] = [],
                                   delegation: DelegationResult? = nil) -> TranscriptMessage {
        toolResult(id, at(stamp), id: callID, text: text, files: files, delegation: delegation)
    }

    private static func toolResult(_ id: String, _ date: Date?, id callID: String, text: String, files: [AgentFileReference] = [],
                                   delegation: DelegationResult? = nil) -> TranscriptMessage {
        TranscriptMessage(
            id: id, role: .user, date: date,
            parts: [.toolResult(callID: callID, text: text, isError: false, delegation: delegation)] + files.map(TranscriptPart.agentFile))
    }

    /// Write 新建檔案的結果:檔案卡片帶寫入的內容與大小。
    private static func created(_ path: String, _ content: String) -> AgentFileReference {
        AgentFileReference(
            origin: .created, path: path, snapshot: .content(String(content.prefix(AgentFileReference.snapshotLimit)),
            isTruncated: content.count > AgentFileReference.snapshotLimit), byteCount: content.utf8.count)
    }

    /// Read 圖片(PNG)的結果:路徑留空(由聊天以同一則的呼叫對回),大小與像素尺寸來自 Demo 圖片。
    private static func imageResult(_ id: String, _ stamp: String, id callID: String, size: (width: Int, height: Int)) -> TranscriptMessage {
        toolResult(id, stamp, id: callID, text: "", files: [AgentFileReference(
            origin: .readImage, path: "", byteCount: DemoImages.encodedSize(width: size.width, height: size.height),
            mediaType: "image/png", pixelSize: ImagePixelSize(width: size.width, height: size.height))])
    }
}

private extension TranscriptMessage {
    /// 子 Agent 的對話(sidechain)。
    var sidechain: TranscriptMessage {
        TranscriptMessage(id: id, role: role, date: date, isSidechain: true, parts: parts)
    }
}
