import Foundation

/// 送出 prompt 的結果(行為規格 §3.6 的三態，加上「什麼都沒送出」的情況)。
public enum PromptOutcome: Sendable, Equatable {
    /// 已送達：主機觀察到 agent 開始工作或停下來問問題。
    case delivered
    /// Slash 指令或 Claude 的 `!` 指令已交給主機(不等待、不確認，R-P15、F6.4)。
    case submittedCommand
    /// 沒有反應:herdr 送了文字，但 agent 沒有接住(停滯);文字可能還在 agent 的輸入框裡。
    case noResponse
    /// 無法確認：可能已送到，也可能沒有。**不可自動重送**(§7.3)。
    case unconfirmed(UnconfirmedReason)
    /// agent 正在等一個問題(`agent_blocked`/`agent_input_pending`):什麼都沒送出。
    case needsAnswer
    /// herdr 拒絕了請求，什麼都沒送出。訊息是 herdr 原文。
    case rejected(message: String)
    /// 對話來源拒絕或不支援這個動作:什麼都沒送出。
    case actionRefused
    /// 對話來源現在不能用(主機拒收,什麼都沒送出)。
    case sourceUnavailable
    /// 這支裝置配對成唯讀，主機服務拒絕寫入：什麼都沒送出。
    case readOnlyDevice
    /// 主機送出前比對發現對象的對話已變更(`pane_changed`,#304):什麼都沒送出。
    case paneChanged
}

/// 無法確認的原因。
public enum UnconfirmedReason: Sendable, Equatable {
    /// 連線在送出時斷了(或期限到):訊息可能已到，重送前先看聊天(#83)。
    case connectionLost
    /// 只知道文字寫進了終端機，agent 沒有反應，也不能安全地補 Enter:訊息可能卡在終端機裡。
    case mayBeInTerminal
    /// 已送進 Codex,但只能靠對話紀錄確認(R-P09)。
    case codexNoReceipt
    /// 主機說可能寫進去了、但無法證明(其他來源的 `unproven`):先看聊天。
    case unproven
    /// 主機服務在這則做完前重啟了(`request_interrupted`,#892):結果不明,先看聊天;再送要用新的送出識別碼。
    case hostRestarted

    /// 送出識別碼能不能沿用的唯一規則(#892):只有主機沒有回覆時才沿用,主機才認得出是同一則。
    /// 回覆過的(含無法證明)主機已記下結果,沿用只會拿回舊結果、永遠送不出去。
    public var hostDidNotReply: Bool { self == .connectionLost }
}

/// 中斷的結果(F6.7)。
public enum StopOutcome: Sendable, Equatable {
    /// 已離開 working;帶回當下讀到的狀態(pane 沒有 agent 時 `nil`)。
    case stopped(AgentStatus?)
    /// 主機收下了停止要求,還不知道停了沒(其他來源的對話)。
    case requested
    /// 主機或對話來源沒有做(不支援、不允許、現在不能用):什麼都沒停。
    case refused
    /// 3 秒後仍在工作。
    case stillWorking
    /// 連 Esc 都送不出去。
    case failed
    /// 送出 Esc 後讀不到狀態：不知道停了沒。
    case unconfirmed
    /// 停背景子代理送出後,連線在主機回覆前中斷:同樣不知道停了沒,但說得出原因。
    case connectionLost
    /// agent 在等你回答：什麼都沒送(中斷可能把問題關掉)。
    case needsAnswer
    // 以下只有主機停(`agent.stop`,#1577)才會回:
    /// 停好了,但還有背景子代理或背景指令在跑。
    case stoppedWithRemaining(agents: Int, shells: Int)
    /// 主回合沒有在跑、只剩背景子代理:什麼都沒送,要停得先問使用者。
    case backgroundOnly(agents: Int, shells: Int)
    /// 沒有可停的;什麼都沒送(背景指令停不掉,只回個數)。
    case nothingRunning(shells: Int)
    /// 背景子代理沒停成,還有 `agents` 個在跑。
    case backgroundStillRunning(agents: Int)
    /// 主機讀不出畫面:什麼都沒送。
    case unreadable
    /// 對話已換成別的:什麼都沒送。
    case conversationChanged
}

/// 強制結束的結果(F6.7)。
public enum ForceQuitOutcome: Sendable, Equatable {
    /// 已送出 ctrl+c(不確認結果)。
    case sent
    /// agent 在等你回答：什麼都沒送。
    case needsAnswer
    /// agent 已經不在工作：什麼都沒送。
    case notWorking
    /// 讀不到狀態或送不出去。
    case failed
}

/// 送出 prompt、補 Enter 與中斷的規則(行為規格 F6.5、F6.7、§3.6、§7.3)。
///
/// - prompt 路徑:`agent.prompt` 帶 `wait: {until: [working, blocked], timeout_ms: 8000}`,我方期限 8+20 秒。
/// - **連線層失敗不盲目重送**:主機可能已經執行，只是回應遺失。只有帶送出識別碼、且主機認得識別碼時(#892),
///   才以同一個識別碼依 `PromptResendSchedule` 指數退避自動重送——主機認得識別碼就回第一次的結果,Agent 只收到一次。
/// - fallback Enter 只在「主機只回報寫進終端機」、agent 原本不在工作、3.5 秒內沒有變化、
///   且**新鮮讀到** `idle`/`done` 時送一個;永不對 `blocked` 補 Enter(R-P03)。
/// - Slash 指令與 Claude 的 `!` 指令不等待、不補 Enter(R-P15、F6.4)。
public struct PromptDelivery: Sendable {
    private let client: HerdrClient
    private let sleep: Sleep
    private let resendSchedule: PromptResendSchedule

    public init(client: HerdrClient, sleep: @escaping Sleep = Sleeping.task, resendSchedule: PromptResendSchedule = .standard) {
        self.client = client
        self.sleep = sleep
        self.resendSchedule = resendSchedule
    }

    /// 送出 `text` 給 `agent`(呼叫端已用新鮮的 snapshot 確認過目標)。
    /// `expectedSession` 是 app 看到的 session,交給主機在送出前比對(HTTPS 主機;SSH 主機由呼叫端的新鮮 snapshot 確認)。
    /// `submission` 帶送出識別碼(#892):主機收下時通知、斷線後以同一個識別碼自動重送。
    public func send(_ text: String, to agent: Agent, expectedSession: String? = nil, submission: PromptSubmission? = nil) async -> PromptOutcome {
        let expectation = SendExpectation(session: expectedSession, submission: submission)
        if Self.isSlashCommand(text, kind: agent.kind) || Self.isShellCommand(text, kind: agent.kind) {
            return await sendSlashCommand(text, to: agent, expecting: expectation)
        }
        let reply: PromptReply
        do {
            reply = try await prompt(target: agent.paneID, text: text, wait: .seconds(8), expecting: expectation)
        } catch HostServiceError.readOnlyDevice {
            return .readOnlyDevice
        } catch HostServiceError.paneChanged {
            return .paneChanged
        } catch HostServiceError.agentSourceUnavailable {
            return .sourceUnavailable
        } catch is HostRequestOutcomeUnknown {
            // 可能已寫入:不自動重送,手動重試也換新的識別碼(不是「連線中斷」)。
            return .unconfirmed(.unproven)
        } catch {
            // 帶識別碼而主機沒有回覆:一律是「連線中斷」(不分 agent),重試可以沿用識別碼。
            if submission != nil, PromptResendSchedule.isResendable(error) { return .unconfirmed(.connectionLost) }
            if let error = error as? HerdrError { return outcome(of: error, agent: agent) }
            return Self.unconfirmedOutcome(for: agent)
        }
        guard reply.writtenOnly else { return .delivered }
        // 主機服務 0.17.0 已自己等待並補過 Enter(#734):確認了就是送達,不再自己補。
        // `false`(補了仍沒反應)與沒有欄位(舊版主機服務、沒帶 wait)照舊規則,app 還可以再補一次。
        if reply.submitConfirmed == true { return .delivered }
        if !AgentCatalog.profile(forHerdrName: agent.kind).input.givesDeliveryReceipt { return .unconfirmed(.codexNoReceipt) }
        // agent 原本就在工作:prompt 只會排隊，不等(F6.5)。
        if agent.status == .working { return .delivered }
        return await confirmWrittenPrompt(paneID: agent.paneID, expecting: expectation)
    }

    /// Slash 指令與 `!` 指令：不帶 wait、絕不補 Enter(R-P15)。`!` 指令在 agent 的 shell 執行，agent 不會進入 working,
    /// 等待只會逾時(#43);確認靠對話紀錄出現 shell 區塊。
    private func sendSlashCommand(_ text: String, to agent: Agent, expecting expectation: SendExpectation) async -> PromptOutcome {
        do {
            _ = try await prompt(target: agent.paneID, text: text, wait: nil, expecting: expectation)
            return .submittedCommand
        } catch HostServiceError.readOnlyDevice {
            return .readOnlyDevice
        } catch HostServiceError.paneChanged {
            return .paneChanged
        } catch HostServiceError.agentSourceUnavailable {
            return .sourceUnavailable
        } catch is HostRequestOutcomeUnknown {
            return .unconfirmed(.unproven)
        } catch let error as HerdrError {
            if case .herdr = error { return outcome(of: error, agent: agent) }
            return .unconfirmed(.connectionLost)
        } catch {
            return .unconfirmed(.connectionLost)
        }
    }

    /// 送出 `agent.prompt`;帶送出識別碼且主機認得時,連線層失敗以同一個識別碼依退避排程重送。
    private func prompt(target: String, text: String, wait: Duration?, expecting: SendExpectation) async throws -> PromptReply {
        let client = client
        let operation: @Sendable () async throws -> PromptReply = {
            try await client.prompt(target: target, text: text, wait: wait, expecting: expecting)
        }
        guard expecting.submission != nil else { return try await operation() }
        return try await resendSchedule.resending(sleep: sleep, isSupported: { await client.supportsIdempotentSend() },
            onResend: { expecting.submission?.onResend() }, operation)
    }

    private func outcome(of error: HerdrError, agent: Agent) -> PromptOutcome {
        switch error {
        case .herdr(code: HerdrError.requestInterruptedCode, _):
            // 主機服務重啟前沒做完:結果不明,不自動重送(#892)。
            return .unconfirmed(.hostRestarted)
        case .herdr(code: "agent_blocked", _), .herdr(code: "agent_input_pending", _):
            return .needsAnswer
        case .herdr(code: "timeout", _), .herdr(code: "agent_prompt_stalled", _):
            // Codex 在共用 app server 下可能沒有輸入框狀態可看：只靠對話紀錄確認(R-P09)。
            return AgentCatalog.profile(forHerdrName: agent.kind).input.givesDeliveryReceipt ? .noResponse : .unconfirmed(.codexNoReceipt)
        case .herdr(let code, _) where HerdrError.actionNotDoneCodes.contains(code):
            return .actionRefused
        case .herdr(_, let message):
            return .rejected(message: message)
        case .noResponse, .malformedResponse, .deadlineExceeded:
            // 傳輸層失敗 ≠ 停滯：不知道有沒有送到(§3.6、R-P05)。
            return Self.unconfirmedOutcome(for: agent)
        }
    }

    /// 不知道有沒有送到:沒有回條的 agent 只能靠對話紀錄確認,其他是連線中斷。
    private static func unconfirmedOutcome(for agent: Agent) -> PromptOutcome {
        AgentCatalog.profile(forHerdrName: agent.kind).input.givesDeliveryReceipt ? .unconfirmed(.connectionLost) : .unconfirmed(.codexNoReceipt)
    }

    /// 主機只知道文字寫進了終端機：等 3.5 秒看 agent 有沒有開始工作;沒有，就新鮮地讀一次狀態，
    /// **只有主機明確回報 `idle` 或 `done`** 才補一個 Enter,再等 2.5 秒(F6.5、R-P03)。
    /// 補的 Enter 也帶同樣的比對：這段時間 pane 換了對話就不送。
    private func confirmWrittenPrompt(paneID: String, expecting expectation: SendExpectation) async -> PromptOutcome {
        let reacting: [AgentStatus] = [.working, .blocked]
        switch try? await client.waitForAgent(target: paneID, until: reacting, timeout: .milliseconds(3500)) {
        case true?: return .delivered
        case false?: break
        case nil: return .unconfirmed(.mayBeInTerminal)
        }
        guard let status = try? await client.snapshot().agents.first(where: { $0.paneID == paneID })?.status,
              status == .idle || status == .done else {
            return .unconfirmed(.mayBeInTerminal)
        }
        do {
            try await client.sendKeys(paneID: paneID, keys: ["enter"], expecting: expectation)
        } catch {
            return .unconfirmed(.mayBeInTerminal)
        }
        let reacted = (try? await client.waitForAgent(target: paneID, until: reacting, timeout: .milliseconds(2500))) ?? false
        return reacted ? .delivered : .unconfirmed(.mayBeInTerminal)
    }

    /// 會讓 agent 打開面板或執行本地指令的 slash 指令:`/` 接字母開頭的名稱，之後是空白或結尾(F6.5)。
    /// 只有設定檔的輸入組認得 slash 指令的 agent 才算。
    public static func isSlashCommand(_ text: String, kind: String) -> Bool {
        guard AgentCatalog.profile(forHerdrName: kind).input.acceptsSlashCommands, text.hasPrefix("/") else { return false }
        let name = text.dropFirst().prefix { !$0.isWhitespace }
        guard let first = name.first, first.isASCII, first.isLetter else { return false }
        return !name.contains("/")
    }

    /// shell 模式(F6.4):草稿以 `!` 開頭,且 agent 的輸入組開放(目前只有 Claude Code)。
    public static func isShellCommand(_ text: String, kind: String) -> Bool {
        AgentCatalog.profile(forHerdrName: kind).input.acceptsShellCommands && text.hasPrefix("!")
    }

    // MARK: - 中斷

    /// 停止(F6.7、#1577):主機宣告 `agent_stop` 就交給主機判斷(`agent.stop`),app 不送任何按鍵,只依回報顯示。
    /// 舊主機,或主機回 `unsupported`(這個 Agent 不由主機停)時,主回合照舊由 app 送 Esc(`stopWithEscape`)。
    /// 主機讀不出畫面(`unreadable`)時不退回送 Esc:使用者決定 app 不自己判斷,照實說沒有停。
    /// 背景子代理只能經主機停,沒有 Esc 後備。
    /// `allowsKeyFallback` 為 false(沒有 herdr Pane 的對話)時只由主機停:永遠不送按鍵,做不到就照實說。
    public func stop(
        paneID: String, target: AgentStopTarget = .turn, session: String? = nil, allowsKeyFallback: Bool = true
    ) async -> StopOutcome {
        if !allowsKeyFallback {
            return await stopByHost(paneID: paneID, target: target, session: session, allowsKeyFallback: false) ?? .refused
        }
        if await client.hostAdvertises(.agentStop) != false,
            let outcome = await stopByHost(paneID: paneID, target: target, session: session, allowsKeyFallback: true) {
            return outcome
        }
        guard target == .turn else { return .failed }
        return await stopWithEscape(paneID: paneID)
    }

    /// 只停一個背景子代理(#1722):只經主機、只送一次,沒有送按鍵的後備。
    public func stopSubagent(paneID: String, agentID: String, session: String?) async -> SubagentStopResult {
        let report: AgentStopReport
        switch await requestStop(paneID: paneID, target: .subagent(id: agentID), session: session) {
        case .success(let reply): report = reply
        case .failure(.updateRequired), .failure(.unsupported): return .init(outcome: .hostServiceOutdated)
        case .failure(.conversationChanged): return .init(outcome: .conversationChanged)
        case .failure(.readOnly): return .init(outcome: .readOnly)
        case .failure(.refused): return .init(outcome: .refused)
        case .failure(.notSent): return .init(outcome: .failed)
        // 送出後沒有回覆:不知道停了沒,也不自動再送。
        case .failure(.unconfirmed), .failure(.connectionLost): return .init(outcome: .unconfirmed)
        }
        let outcome: SubagentStopOutcome = switch report.outcome {
        case .stopped: .stopped
        case .alreadyEnded, .nothingRunning: .alreadyEnded
        case .ambiguous: .ambiguous
        case .inputNotEmpty: .inputNotEmpty
        case .unsupported: .unsupported
        case .blocked: .needsAnswer
        case .unreadable: .unreadable
        case .notStopped, .accepted, .backgroundOnly: .unconfirmed
        }
        return .init(outcome: outcome, leftovers: report.leftovers)
    }

    /// `agent.stop` 失敗的分類,停全部與只停一個共用。
    private enum StopRequestFailure: Error {
        case updateRequired, unsupported, conversationChanged, readOnly, refused, notSent, connectionLost, unconfirmed
    }

    private func requestStop(paneID: String, target: AgentStopTarget, session: String?) async -> Result<AgentStopReport, StopRequestFailure> {
        do {
            return .success(try await client.stopAgent(paneID: paneID, target: target, expecting: SendExpectation(session: session)))
        } catch HostServiceError.hostServiceUpdateRequired {
            return .failure(.updateRequired)
        } catch HostServiceError.unsupported {
            return .failure(.unsupported)
        } catch HostServiceError.paneChanged {
            return .failure(.conversationChanged)
        } catch HostServiceError.readOnlyDevice {
            return .failure(.readOnly)
        } catch HostServiceError.agentSourceUnavailable {
            return .failure(.refused)
        } catch HerdrError.herdr(let code, _) where HerdrError.actionNotDoneCodes.contains(code) {
            return .failure(.refused)
        } catch HerdrError.herdr {
            return .failure(.notSent)
        } catch is RequestNotSentError {
            return .failure(.notSent)
        } catch HostServiceError.connectionLost {
            return .failure(.connectionLost)
        } catch {
            return .failure(.unconfirmed)
        }
    }

    /// `nil`:這台主機(或這個 Agent)不由主機停,什麼都沒送。
    private func stopByHost(paneID: String, target: AgentStopTarget, session: String?, allowsKeyFallback: Bool) async -> StopOutcome? {
        let report: AgentStopReport
        switch await requestStop(paneID: paneID, target: target, session: session) {
        case .success(let reply): report = reply
        case .failure(.updateRequired): return nil
        case .failure(.conversationChanged): return .conversationChanged
        case .failure(.refused): return .refused
        // 唯讀或根本沒送出:可以直接再試。
        case .failure(.readOnly), .failure(.notSent): return .failed
        // 送出後沒有回覆:主機可能已經送鍵,不知道停了沒。
        case .failure(.connectionLost): return target == .background ? .connectionLost : .unconfirmed
        case .failure(.unsupported), .failure(.unconfirmed): return .unconfirmed
        }
        let (agents, shells) = (report.backgroundAgents, report.backgroundShells)
        switch report.outcome {
        case .stopped: return agents > 0 || shells > 0 ? .stoppedWithRemaining(agents: agents, shells: shells) : .stopped(.idle)
        case .backgroundOnly: return .backgroundOnly(agents: agents, shells: shells)
        case .nothingRunning: return .nothingRunning(shells: shells)
        case .blocked: return .needsAnswer
        case .notStopped:
            if target == .background { return .backgroundStillRunning(agents: agents) }
            // 其他來源的 `not_stopped` 是「無法確認有沒有停」,不是確定還在跑。
            return allowsKeyFallback ? .stillWorking : .unconfirmed
        // 主回合判不出來:退回 app 既有的 Esc 路徑(主機 ADR-0037 允許);背景子代理沒有後備,照實說。
        case .unreadable: return allowsKeyFallback && target == .turn ? nil : .unreadable
        case .unsupported: return nil
        case .accepted: return .requested
        // 只有「只停一個」會回(#1722),停主回合與停全部收不到。
        case .alreadyEnded, .ambiguous, .inputNotEmpty: return .failed
        }
    }

    /// 舊方式:送**一個** Esc(第二個會打開 Claude 的回溯選單),之後每 500ms 讀狀態、最多 3 秒，
    /// 等它離開 working;讀不到狀態回報無法確認(#220)。主機會把不認得的鍵名當文字收下，所以「鍵被接受」不代表停了。
    /// 送前重讀狀態：只在 working 時送;「需要你」的 agent 一個按鍵都不送(中斷可能把問題關掉)。
    private func stopWithEscape(paneID: String) async -> StopOutcome {
        switch await freshInterruptTarget(paneID: paneID) {
        case .unknown: return .failed
        case .needsYou: return .needsAnswer
        // 已經停了：多一個 Esc 會打開 Claude 的回溯選單。
        case .notWorking(let status): return .stopped(status)
        case .working: break
        }
        do {
            try await client.sendKeys(paneID: paneID, keys: ["esc"])
        } catch {
            return .failed
        }
        for _ in 0..<6 {
            do {
                try await sleep(.milliseconds(500))
            } catch {
                return .stillWorking
            }
            guard let snapshot = try? await client.snapshot() else { return .unconfirmed }
            let status = snapshot.agents.first(where: { $0.paneID == paneID })?.status
            if status != .working { return .stopped(status) }
        }
        return .stillWorking
    }

    /// 強制結束：送前重讀狀態，在 working 才送 `ctrl+c`,不確認結果(F6.7;呼叫端先請使用者確認)。
    public func forceQuit(paneID: String) async -> ForceQuitOutcome {
        switch await freshInterruptTarget(paneID: paneID) {
        case .unknown: return .failed
        case .needsYou: return .needsAnswer
        case .notWorking: return .notWorking
        case .working: break
        }
        do {
            try await client.sendKeys(paneID: paneID, keys: ["ctrl+c"])
            return .sent
        } catch {
            return .failed
        }
    }

    private enum InterruptTarget {
        case working
        case needsYou
        case notWorking(AgentStatus?)
        case unknown
    }

    /// 中斷前重讀**新鮮的** snapshot:畫面上的狀態可能是 2 秒前的。「需要你」(blocked,或閒置但 `input_pending`)
    /// 永不中斷——Esc／ctrl+c 可能把問題關掉(F6.7);讀不到狀態也不送。
    private func freshInterruptTarget(paneID: String) async -> InterruptTarget {
        guard let snapshot = try? await client.snapshot() else { return .unknown }
        guard let agent = snapshot.agents.first(where: { $0.paneID == paneID }) else { return .notWorking(nil) }
        if agent.status == .blocked || (agent.inputPending && agent.status != .working) { return .needsYou }
        return agent.status == .working ? .working : .notWorking(agent.status)
    }
}
