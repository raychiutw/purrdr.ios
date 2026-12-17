import Foundation
import Testing

/// app 不比對 Agent 輸出文字的原始碼守門(#1413、spec #1401、ADR-0037):
/// 從對話紀錄或終端機畫面推導出的狀態一律由主機服務解析、經協定送結構化欄位;`src/` 不能再有比對 Agent 文字的入口。
/// 這份取代先前三份各自為政的守門(`NoSwiftTranscriptParserGuardTests`、`NoHostDisplayParsingGuardTests`、
/// `NoScreenQuestionAnswerGuardTests`),共用一份禁用名單與一套掃描:**新增禁用項只改下面的表**。
/// 測試替身扮演主機用的實作放 `tests/PurrdrTestSupport`,不在 `src/`。
@Suite("app 不比對 Agent 輸出文字(原始碼守門)", .timeLimit(.minutes(1)))
struct NoAgentTextParsingGuardTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// 一條禁用規則:pattern 是 Swift 正則,`reason` 說明為什麼不能加回來(失敗訊息會帶出)。
    struct Rule: Sendable, CustomTestStringConvertible {
        let pattern: String
        let reason: String
        var testDescription: String { pattern }
    }

    /// 已刪除的檔案(在 `src/` 底下不得再出現)。
    static let forbiddenFiles: [(path: String, reason: String)] = [
        ("src/PurrdrCore/ClaudeTranscriptParser.swift", "對話紀錄解析歸主機(ADR-0024、#819)"),
        ("src/PurrdrCore/ClaudeDelegationParsing.swift", "對話紀錄解析歸主機(ADR-0024、#819)"),
        ("src/PurrdrCore/LivePreview.swift", "即時預覽讀 pane.screen_state(#1409)"),
        ("src/PurrdrCore/PromptSuggestion.swift", "建議提示詞讀 pane.screen_state(#1409)"),
        ("src/PurrdrCore/AgentsPane.swift", "背景 agents 窗格讀 pane.screen_state(#1410)"),
        ("src/PurrdrAgentFeatures/ClaudeStatusBar.swift", "狀態列警告讀 pane.screen_state(#1410)"),
        ("src/PurrdrCore/BlockedPrompt.swift", "需要你由主機判讀,不讀畫面(#1408)"),
        ("src/PurrdrCore/AnswerKeys.swift", "回答走結構化答案,不逐鍵作答(#1404、#1408)"),
        ("src/PurrdrAgentFeatures/AnswerFlow.swift", "回答走結構化答案,不逐鍵作答(#1404、#1408)"),
        ("src/PurrdrCore/DelegationResultText.swift", "委派結果讀 delegation 欄位(#1405)"),
        ("src/PurrdrCore/QuestionTranscriptLines.swift", "提問結果讀 question 欄位(#1404)"),
        ("src/PurrdrCore/AnsweredCardAnchor.swift", "回答後的卡片狀態由請求與回音決定(#1408)"),
    ]

    /// 禁用名單。每條都是 #1404–#1412 已刪除、不能加回來的比對入口或 Agent 文字字面值。
    static let rules: [Rule] = [
        // 對話紀錄解析(#819、ADR-0024)
        Rule(pattern: #"\bClaudeTranscriptParser\b"#, reason: "Swift 對話紀錄解析器已刪,解析只在主機服務"),
        Rule(pattern: #"\bclaudeToolResultFiles\b"#, reason: "對話紀錄檔案路徑辨識歸主機"),
        Rule(pattern: #"\bTranscriptMetadata\.latest\(in:"#, reason: "metadata 解析歸主機"),
        Rule(pattern: #"mutating func update\(with line: String\)"#, reason: "逐行解析對話紀錄歸主機"),
        // 提問與核准、需要你(#1404、#1408)
        Rule(pattern: #"\bBlockedPromptParser\b"#, reason: "需要你的畫面判讀歸主機(agent_requests 的 screen 來源)"),
        Rule(pattern: #"\bBlockedPrompt\b"#, reason: "同上"),
        Rule(pattern: #"\bAnswerKeys\b"#, reason: "不逐鍵作答,回答走 question.answer／permission.answer"),
        Rule(pattern: #"\bAnswerFlow\b"#, reason: "回答流程是結構化請求,不是畫面狀態機"),
        Rule(pattern: #"\bAnswerDialect\b"#, reason: "不依 Agent 畫面方言作答"),
        Rule(pattern: #"\bNeedsYouCard\b"#, reason: "需要你卡片改由 AgentRequestCard 畫"),
        Rule(pattern: #"\bPermissionOptionKind\b"#, reason: "核准選項種類由主機給"),
        Rule(pattern: #"\bAnswerNotice\b"#, reason: "畫面回答的提示隨逐鍵作答刪除"),
        Rule(pattern: #"\bPromptOptionState\b"#, reason: "畫面選項狀態隨逐鍵作答刪除"),
        Rule(pattern: #"\bAnsweredCardAnchor\b"#, reason: "已回答卡片由請求與 AnswerEcho 決定"),
        Rule(pattern: #"\bhidesScreenPrompt\b"#, reason: "不再有畫面提示可隱藏"),
        Rule(pattern: #"\bsuppressesScreenPrompt\b"#, reason: "不再有畫面提示可抑制"),
        Rule(pattern: #"\bQuestionTranscriptLines\b"#, reason: "提問結果讀 toolResult.question,不比對結果文字"),
        // 委派(#1405)
        Rule(pattern: #"\bDelegationResultText\b"#, reason: "委派結果讀 toolResult.delegation,不比對 Async agent launched 等文字"),
        // Agent 控制與切換(#1406、#1407)
        Rule(pattern: #"\bPermissionModeScreen\b"#, reason: "權限模式讀 agent.controls,不解析畫面狀態列"),
        Rule(pattern: #"\bAgentControlObservations\b"#, reason: "控制值的來源優先序在主機"),
        Rule(pattern: #"\bPermissionModeFailure\b"#, reason: "切換結果由 agent.controls.switch 回報"),
        Rule(pattern: #"\bAntigravityStatusLine\b"#, reason: "Antigravity 狀態列讀 agent.controls"),
        Rule(pattern: #"\breadScreenPermissionMode\b"#, reason: "切換不再讀畫面驗證"),
        Rule(pattern: #"\breadPermissionModeFromScreen\b"#, reason: "切換不再讀畫面驗證"),
        Rule(pattern: #"\breadStatusLine\(in\b"#, reason: "狀態列不在 app 讀"),
        // 畫面判讀:預覽、建議、agents 窗格、狀態列(#1409、#1410)
        Rule(pattern: #"\bLivePreview\.(extract|isWritten)\b"#, reason: "即時預覽讀 pane.screen_state"),
        Rule(pattern: #"\bPromptSuggestion\.detect\b"#, reason: "建議提示詞讀 pane.screen_state"),
        Rule(pattern: #"\bAgentsPane\.parse\b"#, reason: "背景 agents 窗格讀 pane.screen_state"),
        Rule(pattern: #"\bClaudeStatusBar\b"#, reason: "狀態列警告讀 pane.screen_state"),
        // 顯示欄位:上傳、工具與模型名稱、預設標題、核准預覽(#1411)
        Rule(pattern: #"\bUploadedImages\.(extract|filePaths|removingFilePaths|isUploadFilePath|isUploadPath)\b"#, reason: "上傳清單讀 uploads 欄位"),
        Rule(pattern: #"\[Image #"#, reason: "上傳標記字面值,app 不比對"),
        Rule(pattern: #"\[Image: source: "#, reason: "上傳標記字面值,app 不比對"),
        Rule(pattern: #"\bdisplayName\(ofTool\b"#, reason: "工具顯示名稱讀 displayName 欄位"),
        Rule(pattern: #"\bdisplayName\(ofModel\b"#, reason: "模型顯示名稱讀 display／modelDisplay 欄位"),
        Rule(pattern: #"hasPrefix\("claude-"\)"#, reason: "不依模型 id 前綴猜顯示名稱"),
        Rule(pattern: #"hasPrefix\("mcp__"\)"#, reason: "不依工具名稱前綴猜顯示名稱"),
        Rule(pattern: #"\bisDefaultTerminalTitle\b"#, reason: "預設標題讀 title_is_default"),
        Rule(pattern: #"\bcontainsUUIDPrefix\b"#, reason: "預設標題讀 title_is_default"),
        Rule(pattern: #"\bTitleRule\b"#, reason: "標題規則歸主機"),
        Rule(pattern: #"\bApprovalText\.(inputPreview|patchPaths)\b"#, reason: "核准預覽讀 permission.preview"),
        Rule(pattern: #"\bAgent\.sessionTitle\b"#, reason: "session 標題讀 session_title"),
        // Pane 終端機結束原因(#1412)
        Rule(pattern: #"hasPrefix\("terminal "\)"#, reason: "終端機結束原因讀 code,不比對 reason 文字"),
        Rule(pattern: #"hasSuffix\(" exited"\)"#, reason: "終端機結束原因讀 code,不比對 reason 文字"),
    ]

    /// 已知例外:app 仍讀 Pane 畫面的地方。只有這一處,新增前先把判讀移到主機。
    /// - Slash 面板(`/model`、`/effort` 開出的面板)的解析 `SlashPanelParser`:ADR-0037 與 spec #1401 沒涵蓋面板操作
    ///   (模型、effort、權限模式的讀取與切換已改走主機),面板由使用者送出 slash 指令後才開、只在聊天畫面短暫監看。
    ///   後續要不要也移到主機另案處理,在那之前**只允許下面兩個檔案使用**,不能擴散。
    static let slashPanelParserAllowedFiles: Set<String> = ["SlashPanel.swift", "ConversationModel.swift"]

    /// 行為特徵:上傳資料夾名稱(`purrdr-uploads`)的比對只屬於檔案存取規則與 Demo 扮演主機;
    /// 其他地方出現就是又在對話文字上認上傳路徑。
    static let uploadFolderAllowedFiles: Set<String> = ["UploadedImages.swift", "HostFileFetching.swift", "DemoTranscripts.swift"]

    /// `src/` 底下的 Swift 檔;`HostServiceProtocol.swift` 是 codegen 產生的協定型別,文件註解會提到標記字串。
    private static func sources() throws -> [SourceTree.Source] {
        try SourceTree.swiftSources(under: root.appending(path: "src")).filter { $0.url.lastPathComponent != "HostServiceProtocol.swift" }
    }

    @Test("已刪除的解析檔不在 src", arguments: forbiddenFiles.map(\.path))
    func deletedFilesStayDeleted(path: String) {
        #expect(!FileManager.default.fileExists(atPath: Self.root.appending(path: path).path), "\(path) 還在")
    }

    @Test("src 沒有任何禁用的 Agent 文字比對入口", arguments: rules)
    func noForbiddenEntryPoint(rule: Rule) throws {
        let compiled = CompiledPatterns([rule.pattern])
        let offenders = try Self.sources().filter { !compiled.matches(in: $0.text).isEmpty }.map(\.url.lastPathComponent)
        #expect(offenders.isEmpty, "\(rule.pattern) 又出現在 \(offenders):\(rule.reason)")
    }

    @Test("上傳資料夾名稱的比對只出現在檔案存取規則,不在對話文字處理")
    func uploadFolderMatchingStaysInAccessRules() throws {
        let compiled = CompiledPatterns([#"purrdr-uploads"#, #"\bisUploadFolderName\b"#])
        let offenders = try Self.sources()
            .filter { !Self.uploadFolderAllowedFiles.contains($0.url.lastPathComponent) && !compiled.matches(in: $0.text).isEmpty }
            .map(\.url.lastPathComponent)
        #expect(offenders.isEmpty, "對話文字處理不得比對上傳資料夾:\(offenders)")
    }

    @Test("已知例外 SlashPanelParser 不擴散到其他檔案")
    func slashPanelParserStaysContained() throws {
        let compiled = CompiledPatterns([#"\bSlashPanelParser\b"#])
        let offenders = try Self.sources()
            .filter { !Self.slashPanelParserAllowedFiles.contains($0.url.lastPathComponent) && !compiled.matches(in: $0.text).isEmpty }
            .map(\.url.lastPathComponent)
        #expect(offenders.isEmpty, "畫面面板解析只允許在 \(Self.slashPanelParserAllowedFiles.sorted()):\(offenders)")
    }

    @Test("ANSI 跳脫序列的處理只服務已知例外的面板解析")
    func ansiStrippingStaysWithSlashPanel() throws {
        let compiled = CompiledPatterns([#"\bANSIText\.strip\b"#])
        let offenders = try Self.sources()
            .filter { !["SlashPanel.swift", "ANSIText.swift"].contains($0.url.lastPathComponent) && !compiled.matches(in: $0.text).isEmpty }
            .map(\.url.lastPathComponent)
        #expect(offenders.isEmpty, "去 ANSI 只為畫面解析而用,新增使用代表又在讀畫面文字:\(offenders)")
    }
}
