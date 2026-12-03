import Foundation
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 從作者 Mac 上真實 Claude Code 2.1.3xx 對話紀錄擷取、去識別化的 `Fixtures/claude-code/session.jsonl`
/// (結構與旗標原樣，文字換成假值)經測試替身扮演的主機算成訊息(app 不解析,#819),這裡驗 app 的對話項目規則。
/// 解析本身的規則在主機服務,以共用案例(`claude-transcript-cases.json`)守住。
@Suite("對話項目:錄製 fixture")
struct ConversationItemsFromFixtureTests {
    static func items(_ lines: [String]) -> [ConversationItem] {
        Conversation.items(from: lines.flatMap(HostSideClaudeTranscript.messages(in:)))
    }

    /// 把對話項目寫成一行好讀的字，期望值依行為規格 §4.1、F5.8 對照 fixture 逐行手算。
    static func describe(_ item: ConversationItem) -> String {
        switch item {
        case .user(let bubble): "user: \(bubble.text)"
        case .agentText(let text): "agent: \(text.markdown.prefix(16))"
        case .skill(let skill): "skill: \(skill.name)"
        case .note(let note): "note: \(note.text.prefix(26))"
        case .subagent(let card): "subagent: \(card.title)"
        case .workflow(let card): "workflow: \(card.name)"
        case .shell(let run): "shell: \(run.command)"
        case .agentFile(let card): "file: \(card.file.name)"
        case .toolRun(let run):
            "tools: " + run.steps.map { step in
                switch step.kind {
                case .thinking: "thinking"
                case .call(let call): call.name + (call.isError ? "!" : "") + (call.result == nil ? "?" : "")
                }
            }.joined(separator: ",")
        }
    }

    /// #418:只有零寬字元、或只有空 code fence 的 assistant text 畫出來是「只有標頭、沒有文字」的列(或空的程式碼框),不產生訊息。
    @Test("對話項目：使用者泡泡、agent 文字、工具串、skill、系統註記依序出現;harness 行與其他 type 不產生項目")
    func fixtureBecomesConversationItems() {
        let items = Self.items(Fixtures.transcriptLines())

        #expect(items.map(Self.describe) == [
            "user: /effort",
            "note: Set effort level to medium",
            "user: 幫我把 CSV 匯出整理一下 🧾",
            "tools: Bash",
            "agent: 測試都過了。先看匯出的欄位順序。",
            "tools: Bash!,thinking",
            "skill: tdd",
            "user: 順便把備註裡的換行處理掉",
            "agent: 收到，備註的換行也一起處理。",
            "tools: Bash,Edit",
            "user: /csv-check",
            "skill: csv-check",
            "agent: CSV 匯出整理好了 ✅,欄位順",
        ])
    }

    @Test("工具串摘要：依種類計數、編輯依路徑去重、失敗另計;skill 不算工具")
    func toolRunSummaryCountsByCategory() {
        let runs = Self.items(Fixtures.transcriptLines()).compactMap { item -> ToolRun? in
            if case .toolRun(let run) = item { return run }
            return nil
        }

        #expect(runs.map(\.summary) == [
            ToolRunSummary(commands: 1),
            ToolRunSummary(thoughts: 1, commands: 1, failures: 1),
            ToolRunSummary(commands: 1, editedFiles: 1),
        ])
        // 列 key 與展開狀態 key 都以第一個步驟命名(#481)。
        #expect(runs[1].id == runs[1].expansionID)
    }

    @Test("工具結果依 tool_use_id 配對，結果的 is_error 標示失敗")
    func toolResultsPairByID() throws {
        let items = Self.items(Fixtures.transcriptLines())
        guard case .toolRun(let run) = items[3], case .call(let call) = run.steps.first?.kind else {
            Issue.record("第 4 項不是工具串")
            return
        }
        #expect(call.input == "swift test --filter CSVExportTests")
        #expect(call.result == "Test run with 12 tests passed after 0.21 seconds.")
        #expect(call.isError == false)
    }

    @Test("沒有 id 的工具結果依先進先出配給沒有 id 的呼叫")
    func toolResultsWithoutIDPairFirstInFirstOut() {
        // 以第 20、22 行為底：拿掉 tool_use 與 tool_result 的 id。
        let call = Fixtures.transcriptLine(20) { Self.editContent(&$0) { $0.removeValue(forKey: "id") } }
        let result = Fixtures.transcriptLine(22) { Self.editContent(&$0) { $0.removeValue(forKey: "tool_use_id") } }

        let items = Self.items([call, result])

        #expect(items.map(Self.describe) == ["tools: Bash"])
    }

    /// R-I15:harness 行(isMeta、isCompactSummary、promptSource system、origin 不是 human)永不成為使用者泡泡。
    @Test("Sidechain 訊息預設隱藏")
    func sidechainIsHiddenByDefault() {
        let sidechain = Fixtures.transcriptLine(11) { $0["isSidechain"] = true }
        #expect(Self.items([sidechain]).isEmpty)
    }

    /// R-I15、#80:API 錯誤、限流是 `<synthetic>` 模型的 assistant 行,保留原文但永不設定 header 模型或 context;#811 起顯示成系統註記。
    /// F5.7:最後一則 assistant 之後的 `/model` 本地指令輸出優先;之後的 assistant 行再蓋回來。
    /// 輸出格式只依行為規格(「Set model to X …」「Kept model as X」),本機沒有真實紀錄可對照。
    @Test("模型顯示名：去掉日期與 [] 尾碼、provider 前綴;非 Claude id 原樣")
    func modelDisplayNames() {
        #expect(TranscriptMetadata.displayName(ofModel: "claude-opus-5-5") == "Opus 5.5")
        #expect(TranscriptMetadata.displayName(ofModel: "claude-opus-4-1-20250805") == "Opus 4.1")
        #expect(TranscriptMetadata.displayName(ofModel: "claude-sonnet-4-20250514") == "Sonnet 4")
        #expect(TranscriptMetadata.displayName(ofModel: "claude-3-5-sonnet-20241022") == "Sonnet 3.5")
        #expect(TranscriptMetadata.displayName(ofModel: "anthropic/claude-opus-5-5[1m]") == "Opus 5.5")
        #expect(TranscriptMetadata.displayName(ofModel: "gpt-5-codex") == "gpt-5-codex")
    }

    @Test("列表預覽：最後一則非工具、非系統的訊息;去掉 markdown 記號、壓縮空白")
    func previewIsLastReadableMessage() {
        let preview = Conversation.preview(of: Fixtures.transcriptLines().flatMap(HostSideClaudeTranscript.messages(in:)))

        #expect(preview?.text == "CSV 匯出整理好了 ✅,欄位順序改成 日期、金額、備註。 | 欄位 | 型別 | 對齊 | |:--|:-:|--:| | date | String | 左 | | amount | Decimal | 右 | | note | String \\| nil | swift static let columns = [\"date\", \"amount\", \"note\"] 細節見 [RFC 4180…")
        #expect(preview?.isFromUser == false)
        #expect(preview?.date != nil)
    }

    static func editContent(_ line: inout [String: Any], _ change: (inout [String: Any]) -> Void) {
        guard var message = line["message"] as? [String: Any], var content = message["content"] as? [[String: Any]] else { return }
        for index in content.indices { change(&content[index]) }
        message["content"] = content
        line["message"] = message
    }
}
