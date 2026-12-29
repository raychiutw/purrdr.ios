import Foundation
import PurrdrTestSupport
import Testing

/// app 不比對 Agent 輸出文字的原始碼守門(#1413、spec #1401、ADR-0037):
/// 從對話紀錄或終端機畫面推導出的狀態一律由主機服務解析、經協定送結構化欄位;`src/` 不能再有比對 Agent 文字的入口。
/// 這份取代先前三份各自為政的守門(`NoSwiftTranscriptParserGuardTests`、`NoHostDisplayParsingGuardTests`、
/// `NoScreenQuestionAnswerGuardTests`),共用一份禁用名單與一套掃描:**新增禁用項只改下面的表**。
/// 同一張表也守「Agent 設定沒有同意流程」(#1487):同意存放、同意 sheet、hook 子開關等型別不得加回 `src/`。
/// 測試替身扮演主機用的實作放 `tests/PurrdrTestSupport`,不在 `src/`。
@Suite("app 不比對 Agent 輸出文字(原始碼守門)")
struct NoAgentTextParsingGuardTests {
    private static var root: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// 一條禁用規則:pattern 是 Swift 正則,`reason` 說明為什麼不能加回來(失敗訊息會帶出)。
    struct Rule: Sendable, CustomTestStringConvertible {
        let pattern: String
        let reason: String
        /// 只有這些檔案(相對路徑或以 `/` 結尾的資料夾)可以出現。
        var allowedIn: [String] = []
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
        ("src/PurrdrCore/SlashPanel.swift", "slash 面板的畫面解析已刪(#1413)"),
        ("src/PurrdrFeatures/SlashPanelCard.swift", "slash 面板畫面已刪(#1413)"),
        ("src/PurrdrCore/ANSIText.swift", "去 ANSI 只為解析畫面文字(#1413)"),
        ("src/PurrdrCore/AnsweredCardAnchor.swift", "回答後的卡片狀態只由請求決定(#1408)"),
        ("src/PurrdrAgentFeatures/AnswerEcho.swift", "回答後的本機回音已刪,狀態只以主機與對話紀錄為準(#1593)"),
        ("src/PurrdrAgentFeatures/BlockedAnswer.swift", "只為回音存在的型別(#1593)"),
        // Agent 設定的同意流程(#1487、spec #1483):啟用 Agent 就是同意
        ("src/PurrdrAgentFeatures/AgentIntegrationConsent.swift", "Agent 整合的同意存放與「之後再說」已刪(#1487)"),
        ("src/PurrdrAgentFeatures/ClaudeHooksSettingsModel.swift", "Claude Code hook 是啟用的一項,不再有獨立開關與同意(#1487)"),
        ("src/PurrdrFeatures/ClaudeHookOffer.swift", "聊天裡不再有 hook 的獨立入口(#1487)"),
        ("src/PurrdrHTTPS/HostServiceAgentIntegration.swift", "舊的 agent_integration.* 訊息 app 不再送,改走 agent_activation(#1487)"),
        ("src/PurrdrFeatures/WriteHostConsent.swift", "統一的「寫入主機設定」同意 sheet 已刪(#1487)"),
    ]

    /// 禁用名單。每條都是 #1404–#1412 已刪除、不能加回來的比對入口或 Agent 文字字面值。
    static let rules: [Rule] = [
        // 對話來源(#1601):能做什麼只看主機給的能力,不以來源名稱分支。
        Rule(pattern: #"(source|sourceName)\??(\.name)?\s*(==|!=)\s*"|case "[Oo]rca"|(==|!=)\s*"[Oo]rca""#, reason: "來源名稱只用來顯示,畫面與 model 不以名稱分支", allowedIn: ["src/PurrdrCore/HostADEs.swift"]),
        // 主機上的工具(#1716):只有 `HostADEs` 認得 herdr 與 Orca;Demo 扮演主機、要送出識別碼。
        Rule(
            pattern: #"\bherdrID\b|\b(id|ade)\s*(==|!=)\s*"([Hh]erdr|[Oo]rca)"|case "([Hh]erdr|[Oo]rca)"|source:\s*"([Hh]erdr|[Oo]rca)""#,
            reason: "畫面與 model 只讀 HostADEs,不以工具名稱分支", allowedIn: ["src/PurrdrCore/HostADEs.swift", "src/PurrdrDemo/"]),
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
        Rule(pattern: #"\bAnsweredCardAnchor\b"#, reason: "已回答卡片只由請求決定"),
        // 回答後的本機回音「你選了…」(#1593):壽命靠推測對話位置,沒有必定結束的條件,整套刪除;
        // 回答的狀態只以主機回報為準、內容以對話紀錄為準。「送出訊息的回音」(ConversationEntry.echo)是另一回事,不在此限。
        Rule(pattern: #"\b(AnswerEcho\w*|answerEcho\w*|AnsweredPrompt\w*)\b"#, reason: "回答後的本機回音已刪(#1593)"),
        Rule(pattern: #"\b(echoAnchorProviders|recordEcho|permissionEcho|questionEcho|lastAnswer|refreshAnsweredCard)\b"#, reason: "同上,錨點與回音的寫入、讀取入口"),
        Rule(pattern: #"prompt\.answered|You chose"#, reason: "同上,回音畫面與字串"),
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
        // slash 面板(#1413):`/model`、`/effort` 改開控制項 sheet,不送到終端機、不讀畫面
        Rule(pattern: #"\bSlashPanelParser\b"#, reason: "slash 面板的畫面解析已刪,`/model`、`/effort` 開控制項由主機切換"),
        Rule(pattern: #"\bSlashPanel(Option|Slider|Action|Bar|Content|Controls|Presentation|Layout)?\b"#, reason: "同上,不再有面板型別"),
        Rule(pattern: #"\bwatchForPanel\b"#, reason: "不再監看畫面等面板出現"),
        Rule(pattern: #"\brefreshPanel\b"#, reason: "不再讀畫面找面板"),
        Rule(pattern: #"\b(operatePanel|dismissPanel|panelWatch\w*)\b"#, reason: "不再逐鍵操作面板"),
        Rule(pattern: #"\bPaneScreenRound\.Need\b|\bscreen\(for need\b"#, reason: "app 不讀 Pane 畫面文字,只讀 pane.screen_state"),
        Rule(pattern: #"\breadsPanels\b|\bPanelStyle\b"#, reason: "畫面方言不再有面板格式"),
        Rule(pattern: #"\bANSIText\b"#, reason: "去 ANSI 只為解析畫面文字而用,app 不解析;測試替身另有一份在 tests/PurrdrTestSupport"),
        Rule(pattern: #"\bpanelKeysFailed\b"#, reason: "面板逐鍵送出的失敗提示隨面板刪除"),
        // Pane 終端機結束原因(#1412)
        Rule(pattern: #"hasPrefix\("terminal "\)"#, reason: "終端機結束原因讀 code,不比對 reason 文字"),
        Rule(pattern: #"hasSuffix\(" exited"\)"#, reason: "終端機結束原因讀 code,不比對 reason 文字"),
        // 備援訊號改吃連線層的撥號事件(#1495、spec #1494):不從讀取結果與錯誤型別反推
        Rule(pattern: #"\bfailoverObserver\b"#, reason: "備援看連線層的 DialEvent(attachDialEvents),不從 HostUpdates 的讀取結果反推"),
        Rule(pattern: #"\bFailoverClassifier\b"#, reason: "錯誤分類在連線層發生處做(DialFailure.classify)"),
        Rule(pattern: #"\bFailoverSignal\b"#, reason: "備援訊號改為 DialEvent"),
        // Agent 設定的同意流程(#1487、spec #1483)
        Rule(pattern: #"\bAgentIntegrationConsent(Sheet|Storing)?\b"#, reason: "Agent 整合不再逐台主機同意"),
        Rule(pattern: #"\b(InMemory|UserDefaults)AgentIntegrationConsent\b"#, reason: "同意存放已刪"),
        Rule(pattern: #"\bagentIntegrationConsent\b"#, reason: "同意存放已刪(含 modifier 與依賴欄位)"),
        Rule(pattern: #"\bWriteHostConsent(Sheet)?\b|\bwriteHostConsent\("#, reason: "統一的同意 sheet 已刪,啟用 Agent 就是同意"),
        Rule(pattern: #"\bClaudeHooksSettingsModel\b"#, reason: "hook 是啟用的一項,狀態讀 agent_activation"),
        Rule(pattern: #"\b(ClaudeHookOffer|claudeHookOffer)\b"#, reason: "聊天的 hook 入口併入同一張狀態卡"),
        Rule(pattern: #"\b(AgentIntegrationProviding|HostServiceAgentIntegration|AgentIntegrationInstallOutcome)\b"#, reason: "舊的整合安裝介面已刪,聊天只送 agent_activation.enable"),
        Rule(pattern: #"demoAgentIntegration"#, reason: "「Agent 還沒啟用」的 Demo 情境已刪,規則由 model 測試守"),
        Rule(pattern: #"\bshouldAskProactively\b"#, reason: "Agent 設定不再主動詢問"),
        Rule(pattern: #"\b(AntigravityHooksSettingsModel|AntigravityHooksSection|CodexPaneTitleSettingsModel|CodexPaneTitleSection|CodexLauncherSection)\b"#, reason: "子開關已刪,隨 Agent 開關一起啟用"),
    ]

    /// 已知例外(相對於 repo 根目錄的路徑加 pattern):**已清空**(#1413 刪掉 slash 面板後,app 不再有任何讀 Agent 畫面文字的地方)。
    /// 若日後真有不得不留的例外,在這裡逐條登記路徑、pattern、原因與追蹤票;`exceptionsAreEmpty` 會擋住悄悄加入。
    static let knownExceptions: [(path: String, pattern: String, reason: String, ticket: String)] = []

    /// 行為特徵:上傳資料夾名稱(`purrdr-uploads`)的比對只屬於檔案存取規則與 Demo 扮演主機;
    /// 其他地方出現就是又在對話文字上認上傳路徑。
    static let uploadFolderAllowedFiles: Set<String> = [
        "src/PurrdrCore/UploadedImages.swift", "src/PurrdrCore/HostFileFetching.swift", "src/PurrdrDemo/DemoTranscripts.swift",
    ]

    /// `src/` 底下的 Swift 檔;`HostServiceProtocol.swift` 是 codegen 產生的協定型別,文件註解會提到標記字串。
    private static func sources() throws -> [SourceTree.Source] {
        try SourceTree.swiftSources(under: root.appending(path: "src")).filter { relativePath(of: $0) != "src/PurrdrCore/HostServiceProtocol.swift" }
    }

    /// 檔案相對於 repo 根目錄的路徑(白名單與例外一律比相對路徑,不比檔名:同名檔放別處不會被放行)。
    private static func relativePath(of source: SourceTree.Source) -> String {
        let prefix = root.standardizedFileURL.path + "/"
        let path = source.url.standardizedFileURL.path
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    @Test("已知例外清單是空的")
    func exceptionsAreEmpty() {
        #expect(Self.knownExceptions.isEmpty, "不得悄悄新增例外:\(Self.knownExceptions.map(\.path))")
    }

    @Test("已刪除的解析檔不在 src", arguments: forbiddenFiles.map(\.path))
    func deletedFilesStayDeleted(path: String) {
        #expect(!FileManager.default.fileExists(atPath: Self.root.appending(path: path).path), "\(path) 還在")
    }

    @Test("src 沒有任何禁用的 Agent 文字比對入口", arguments: rules)
    func noForbiddenEntryPoint(rule: Rule) throws {
        let compiled = CompiledPatterns([rule.pattern])
        let offenders = try Self.sources()
            .filter { source in
                let path = Self.relativePath(of: source)
                return !compiled.matches(in: source.text).isEmpty
                    && !rule.allowedIn.contains { $0.hasSuffix("/") ? path.hasPrefix($0) : path == $0 }
                    && !Self.knownExceptions.contains { $0.path == path && $0.pattern == rule.pattern }
            }
            .map { Self.relativePath(of: $0) }
        #expect(offenders.isEmpty, "\(rule.pattern) 又出現在 \(offenders):\(rule.reason)")
    }

    @Test("上傳資料夾名稱的比對只出現在檔案存取規則,不在對話文字處理")
    func uploadFolderMatchingStaysInAccessRules() throws {
        let compiled = CompiledPatterns([#"purrdr-uploads"#, #"\bisUploadFolderName\b"#])
        let offenders = try Self.sources()
            .filter { !Self.uploadFolderAllowedFiles.contains(Self.relativePath(of: $0)) && !compiled.matches(in: $0.text).isEmpty }
            .map { Self.relativePath(of: $0) }
        #expect(offenders.isEmpty, "對話文字處理不得比對上傳資料夾:\(offenders)")
    }
}
