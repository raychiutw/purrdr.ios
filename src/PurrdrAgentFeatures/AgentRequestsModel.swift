import Foundation
import Observation
import PurrdrCore

/// 一台主機的 Agent 請求(手機核准)畫面 model:訂閱主機服務推來的請求、決定能不能答、送出回答。
/// 提問卡(#807)共用同一份看板與訂閱。
@MainActor
@Observable
public final class AgentRequestsModel {
    /// 回答的結果。
    public enum AnswerOutcome: Equatable, Sendable {
        case sent
        /// 已拒絕,但理由沒有送到 Agent(主機回 `message_delivered: false`,Codex 才會有)。
        case sentReasonNotDelivered
        /// 主機拒收理由(太長);請求仍在等,卡片保持開著,請使用者縮短(`denyReasonCharacterLimit`)。
        case reasonTooLong
        /// 理由像是含有密碼或金鑰,擋下、什麼都沒送;請使用者改寫或直接拒絕。
        case secretDetected([SecretFinding])
        /// 沒有送出:這支裝置現在不能答(唯讀、離線、主機服務不支援),也不排隊。
        case blocked(AgentRequestAvailability)
        /// 送出時請求已結束(或根本沒有這張卡)。
        case ended
        /// 主機說這題只能在終端機回答;請求仍在等。
        case terminalOnly
        /// 畫面來源的請求:主機的期限到了,沒有確認結果;卡片留下「請到終端機確認」。
        case timedOut
        /// 送出前主機比對發現畫面已經變了(`pane_changed`):這張請求過期,什麼都沒送;卡片保持開著,等主機送來新的請求。
        case screenChanged
        case failed
    }

    public private(set) var board = AgentRequestBoard()
    public private(set) var answerEchoes: [String: AnswerEcho] = [:]
    /// 主機宣告了哪些能力(`hostAdvertises`):`nil` 是還不知道,不提示更新也不擋。
    public private(set) var requestsAdvertised: Bool?
    public private(set) var questionsAdvertised: Bool?
    public private(set) var denyReasonAdvertised: Bool?
    public private(set) var isReadOnly = false
    public private(set) var isOnline = true
    /// 訂閱成立、第一份清單已套用。
    public private(set) var isLive = false

    @ObservationIgnored private let host: any AgentRequestHosting
    @ObservationIgnored private let draftStore: (any QuestionDraftStoring)?
    @ObservationIgnored private var cardModels: [String: QuestionCardModel] = [:]
    @ObservationIgnored private var isRunning = false
    /// 各 Pane 的聊天回報「現在對話位置」的方式(回音的錨點);聊天出現時註冊。
    @ObservationIgnored package var echoAnchorProviders: [String: @MainActor () -> AnswerEcho.Anchor] = [:]

    /// 有接草稿存放(正式組合要有:app 重開後提問草稿還在)。
    package var hasDraftStore: Bool { draftStore != nil }

    /// 這台主機的詳細頁連結(`purrdr://settings/host/<id>`):舊主機的提示接到那裡(主機服務區塊與更新說明);Demo 沒有。
    @ObservationIgnored package let hostSettingsURL: URL?

    public init(host: any AgentRequestHosting, draftStore: (any QuestionDraftStoring)? = nil, hostSettingsURL: URL? = nil) {
        self.host = host
        self.draftStore = draftStore
        self.hostSettingsURL = hostSettingsURL
    }

    /// 主機服務能收發提問(`agent_questions`);沒有就只能到終端機回答。
    public var supportsQuestions: Bool { questionsAdvertised == true }

    /// 這個 Pane 有等待中的提問時,不能送一般訊息(輸入框被提問卡取代)。
    public func blocksMessageSending(paneID: String) -> Bool {
        awaitingQuestionCard(forPane: paneID) != nil
    }

    /// 同一個 Pane 等著回答的提問排隊的位置與來源(只有一個時 total 是 1)。
    public struct QuestionQueuePosition: Equatable, Sendable {
        public var index: Int
        public var total: Int
        /// 提問來自哪個 session(識別碼前 8 碼)。
        public var source: String

        public init(index: Int, total: Int, source: String) {
            self.index = index
            self.total = total
            self.source = source
        }
    }

    public func questionQueuePosition(ofRequest requestID: String) -> QuestionQueuePosition? {
        guard let card = board.cards.first(where: { $0.id == requestID && $0.isAwaiting && $0.request.kind == .question }) else { return nil }
        let queue = board.cards.filter { $0.request.paneId == card.request.paneId && $0.isAwaiting && $0.request.kind == .question }
        guard let index = queue.firstIndex(where: { $0.id == requestID }) else { return nil }
        return QuestionQueuePosition(index: index + 1, total: queue.count, source: String(card.request.sessionId.prefix(8)))
    }

    /// 這個 Pane 等著回答的提問(同一個 Pane 有好幾個時,一次一張,先到的先答)。
    public func awaitingQuestionCard(forPane paneID: String) -> AgentRequestCard? {
        board.cards.first { $0.request.paneId == paneID && $0.isAwaiting && $0.request.kind == .question }
    }

    /// 這張提問卡的作答草稿:有存而且和題目對得上就還原,否則從頭開始。
    public func draft(for card: AgentRequestCard) -> QuestionAnswerSession? {
        guard let content = card.request.question else { return nil }
        if let stored = draftStore?.load(requestID: card.id), stored.isCompatible(with: content) { return stored }
        return QuestionAnswerSession(content: content)
    }

    /// 這張提問卡的互動 model;同一張卡一直拿到同一個(畫面重建不掉狀態)。
    public func questionCardModel(forRequest requestID: String) -> QuestionCardModel? {
        if let existing = cardModels[requestID] { return existing }
        guard let card = board.cards.first(where: { $0.id == requestID }), let session = draft(for: card) else { return nil }
        let created = QuestionCardModel(session: session, requestID: requestID, requests: self)
        cardModels[requestID] = created
        return created
    }

    func question(forRequest requestID: String) -> HostServiceProtocol.QuestionContent? {
        board.cards.first { $0.id == requestID }?.request.question
    }

    /// 還在等、而且能在手機上答(不是只能到終端機)。
    func isAwaitingAnswerableQuestion(_ requestID: String) -> Bool {
        guard let card = board.cards.first(where: { $0.id == requestID }), card.isAwaiting, let content = card.request.question else { return false }
        return content.terminalOnly != true
    }

    public func saveDraft(_ session: QuestionAnswerSession, forRequest requestID: String) {
        guard board.cards.contains(where: { $0.id == requestID && $0.isAwaiting }) else { return }
        draftStore?.save(session, requestID: requestID)
    }

    public var availability: AgentRequestAvailability {
        AgentRequestAvailability.resolve(requestsAdvertised: requestsAdvertised, isReadOnly: isReadOnly, isOnline: isOnline)
    }

    /// 這個 Pane 的卡;主機服務不支援時沒有卡。
    public func card(forPane paneID: String) -> AgentRequestCard? {
        availability == .unsupported ? nil : board.card(forPane: paneID)
    }

    /// 同主機其他 Pane 還在等你回答的請求(核准與提問,先到的在前);主機服務不支援或唯讀裝置(答不了)時沒有(#893)。
    public func otherAwaitingCards(excludingPane paneID: String) -> [AgentRequestCard] {
        guard availability != .unsupported, availability != .readOnly else { return [] }
        return board.cards.filter { $0.isAwaiting && $0.request.paneId != paneID }
    }

    /// 「另有 N 個 Agent 等你」的 N:其他 Pane 裡有等待中請求的 Agent 數(同一個 Pane 多張只算一個)。
    public func otherAwaitingCount(excludingPane paneID: String) -> Int {
        Set(otherAwaitingCards(excludingPane: paneID).map(\.request.paneId)).count
    }

    /// 主機沒宣告 `screen_requests`:沒有 hook 的 Pane 不會有結構化請求,只能到終端機回答。
    /// 能力還沒讀到(離線、剛開)時不提示;讀到了而沒有 `screen_requests`(含連 `agent_requests` 都沒有的舊主機)才提示。
    public var needsScreenRequestsUpdate: Bool { screenRequestsAdvertised == false }

    /// 主機有沒有宣告 `screen_requests`(`hostAdvertises(.screenRequests)`);`nil` 是還不知道,不提示更新。
    public private(set) var screenRequestsAdvertised: Bool?

    /// 載入能力與唯讀,訂閱請求並套用推送,直到串流結束。連不上或串流中斷時標成離線後返回。
    public func observe() async {
        _ = await observeOnce()
    }

    /// 一直觀察;串流中斷或連不上就等一下再試(間隔加倍,上限 30 秒)。主機服務不支援就不再試。同一個 model 只跑一份。
    public func run(sleep: @escaping Sleep = Sleeping.task) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        var delay = Duration.seconds(1)
        while !Task.isCancelled {
            let wasLive = await observeOnce()
            if Task.isCancelled || (requestsAdvertised != nil && availability == .unsupported) { return }
            delay = wasLive ? .seconds(1) : min(delay * 2, .seconds(30))
            do { try await sleep(delay) } catch { return }
        }
    }

    /// 拒絕理由的字數上限(去掉前後空白後;主機服務對三種 Agent 同一個上限)。
    /// 計數單位依 purrdr.host 協定(`permission.answer.message`):「去掉前後空白後最多 2000 個字元」,
    /// 主機是 Rust `chars()`,即 Unicode 純量,所以端上數 `unicodeScalars`(不是 `Character`,組合字元不能少算)。
    public static let denyReasonCharacterLimit = 2_000

    /// 主機服務能收拒絕理由(`deny_reason`);沒有就不顯示說明欄,照舊拒絕。
    public var supportsDenyReason: Bool { denyReasonAdvertised == true }

    /// 這台主機還不能收拒絕理由、而且現在能答:核准卡提示更新主機服務(唯讀與離線不顯示)。
    public var showsDenyReasonUpdateHint: Bool { availability == .canAnswer && !supportsDenyReason }

    /// 輸入列送出的文字可以當拒絕理由的那張核准卡(#976):這個 Pane 的核准還在等、這支裝置現在能答(不是唯讀、離線)、
    /// 主機有宣告 `deny_reason`。其中一項不成立就是 `nil`,輸入列維持一般送出。
    public func denyReasonCard(forPane paneID: String) -> AgentRequestCard? {
        guard availability == .canAnswer, supportsDenyReason,
            let card = board.card(forPane: paneID), card.isAwaiting, card.request.kind == .permission
        else { return nil }
        return card
    }

    /// 提示更新主機服務時附的連結:只在提示出現時才有(`showsDenyReasonUpdateHint`),沒有主機頁就是 `nil`。
    package var denyReasonUpdateLink: URL? { showsDenyReasonUpdateHint ? hostSettingsURL : nil }

    /// 這個 Pane 回答後留在對話裡的回音。
    public func answerEcho(forPane paneID: String) -> AnswerEcho? { answerEchoes[paneID] }

    /// 依回答之後對話的變化決定回音要不要收起(規則在 `AnswerEcho`);`entries` 是聊天目前的對話列。
    package func refreshAnswerEcho(forPane paneID: String, entries: [ConversationEntry]) {
        guard let echo = answerEchoes[paneID], let evidence = echo.evidence(in: entries), echo.isSettled(by: evidence) else { return }
        answerEchoes[paneID] = nil
    }

    private func recordEcho(_ prompt: AnsweredPrompt, forPane paneID: String) {
        answerEchoes[paneID] = AnswerEcho(prompt: prompt, anchor: echoAnchorProviders[paneID]?())
    }

    /// 回音的長度上限(指令與理由截到這個字數)。
    private static let echoLimit = 80

    private static func oneLine(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > echoLimit ? String(flat.prefix(echoLimit)) + "…" : flat
    }

    package static func permissionEcho(_ permission: HostServiceProtocol.PermissionContent, choice: PermissionChoice) -> AnsweredPrompt {
        let summary = oneLine(ApprovalText.preview(toolName: permission.toolName, toolInputJSON: permission.toolInputJson))
        let subject = summary.isEmpty ? permission.toolName : "\(permission.toolName)：\(summary)"
        let text: String
        switch choice {
        case .allowOnce: text = String(localized: "Allowed once")
        case .deny: text = String(localized: "Denied")
        // 機密偵測已在送出前擋下,走到這裡的理由是可以顯示的。
        case .denyWithReason(let reason): text = String(localized: "Denied: \(oneLine(reason))")
        case .option(let index):
            text = optionText(permission, index: index)
        case .optionWithText(let index, let note):
            text = "\(optionText(permission, index: index)): \(oneLine(note))"
        }
        return AnsweredPrompt(question: subject, choice: text)
    }

    private static func optionText(_ permission: HostServiceProtocol.PermissionContent, index: Int) -> String {
        if let option = permission.options.first(where: { $0.index == index }) { return ApprovalText.optionTitle(option) }
        return String(localized: "Chose an option")
    }

    package static func questionEcho(
        _ content: HostServiceProtocol.QuestionContent, answers: [HostServiceProtocol.QuestionAnswerItem]
    ) -> AnsweredPrompt? {
        var lines: [(title: String, answer: String)] = []
        for (index, question) in content.questions.enumerated() {
            guard index < answers.count else { break }
            let item = answers[index]
            var parts = (item.selected ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let text = item.text?.trimmingCharacters(in: .whitespacesAndNewlines) { parts.append(text) }
            parts.removeAll { $0.isEmpty }
            guard !parts.isEmpty else { continue }
            lines.append((question.header ?? question.question, ListFormatter.localizedString(byJoining: parts)))
        }
        guard !lines.isEmpty else { return nil }
        if lines.count == 1 { return AnsweredPrompt(question: lines[0].title, choice: lines[0].answer) }
        return AnsweredPrompt(question: nil, choice: lines.map { "\($0.title)：\($0.answer)" }.joined(separator: "\n"))
    }

    public func answer(_ choice: PermissionChoice, forPane paneID: String) async -> AnswerOutcome {
        guard let card = board.card(forPane: paneID), card.isAwaiting else { return .ended }
        let current = availability
        guard current == .canAnswer else { return .blocked(current) }
        var choice = choice
        var carriesReason = false
        if case .denyWithReason(let text) = choice {
            let reason = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if reason.isEmpty || !supportsDenyReason {
                choice = .deny
            } else {
                guard reason.unicodeScalars.count <= Self.denyReasonCharacterLimit else { return .reasonTooLong }
                let findings = SecretDetection.scan(reason)
                guard findings.isEmpty else { return .secretDetected(findings) }
                choice = .denyWithReason(reason)
                carriesReason = true
            }
        } else if case .optionWithText(let index, let text) = choice {
            // 能輸入文字的選項:文字的規則(去空白、長度、機密偵測)與拒絕理由相同;沒有文字或主機不收文字就只選這一項。
            let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if note.isEmpty || !supportsDenyReason {
                choice = .option(index)
            } else {
                guard note.unicodeScalars.count <= Self.denyReasonCharacterLimit else { return .reasonTooLong }
                let findings = SecretDetection.scan(note)
                guard findings.isEmpty else { return .secretDetected(findings) }
                choice = .optionWithText(index, note)
            }
        }
        do {
            let receipt = try await host.answerPermission(agentRequestID: card.id, choice: choice)
            // 畫面來源:主機送鍵與確認的期限到了,沒有確認結果。回答不自動重送,卡片留下「請到終端機確認」。
            if receipt.timedOut {
                board.apply(.closed(id: card.id, outcome: .unconfirmed))
                return .timedOut
            }
            if carriesReason && receipt.reasonDelivered == false {
                board.markResolved(card.id, as: .deniedReasonNotDelivered)
                return .sentReasonNotDelivered
            }
            board.markAnswered(card.id)
            if let permission = card.request.permission {
                recordEcho(Self.permissionEcho(permission, choice: choice), forPane: card.request.paneId)
            }
            return .sent
        } catch AgentRequestError.gone {
            board.apply(.closed(id: card.id, outcome: .gone))
            return .ended
        } catch AgentRequestError.terminalOnly {
            return .terminalOnly
        } catch AgentRequestError.reasonRejected {
            return .reasonTooLong
        } catch HostServiceError.paneChanged {
            return .screenChanged
        } catch HostServiceError.readOnlyDevice {
            isReadOnly = true
            return .failed
        } catch {
            if Self.isConnectionProblem(error) { isOnline = false }
            return .failed
        }
    }

    /// 提問送出後的結果。
    public enum QuestionOutcome: Equatable, Sendable {
        case adopted
        case answeredElsewhere([HostServiceProtocol.QuestionActualAnswer])
        case gone
        case unconfirmed(leftoverInput: Bool)
        case blocked(AgentRequestAvailability)
        case ended
        case terminalOnly
        /// 送出前主機比對發現畫面已變(`pane_changed`):這張請求過期,草稿留著,等主機送新的請求。
        case screenChanged
        case failed
    }

    public func answerQuestion(
        _ action: HostServiceProtocol.QuestionAction, answers: [HostServiceProtocol.QuestionAnswerItem] = [], note: String? = nil,
        forRequest requestID: String
    ) async -> QuestionOutcome {
        guard let card = board.cards.first(where: { $0.id == requestID }), card.isAwaiting, let question = card.request.question else { return .ended }
        let current = availability
        guard current == .canAnswer else { return .blocked(current) }
        if question.terminalOnly == true { return .terminalOnly }
        do {
            let result = try await host.answerQuestion(agentRequestID: requestID, action: action, answers: answers, note: note)
            defer { pruneDrafts() }
            switch result.outcome {
            case .adopted:
                board.markAnswered(requestID)
                if action == .answer, let prompt = Self.questionEcho(question, answers: answers) {
                    recordEcho(prompt, forPane: card.request.paneId)
                }
                return .adopted
            case .answeredElsewhere:
                let actual = result.actualAnswers ?? []
                board.markResolved(requestID, as: .answeredElsewhere(actual: actual))
                return .answeredElsewhere(actual)
            case .gone:
                board.apply(.closed(id: requestID, outcome: .gone))
                return .gone
            case .unconfirmed, .unrecognized, .timedOut:
                board.apply(.closed(id: requestID, outcome: .unconfirmed))
                return .unconfirmed(leftoverInput: result.leftoverInput == true)
            }
        } catch AgentRequestError.gone {
            board.apply(.closed(id: requestID, outcome: .gone))
            pruneDrafts()
            return .ended
        } catch AgentRequestError.terminalOnly {
            return .terminalOnly
        } catch HostServiceError.paneChanged {
            return .screenChanged
        } catch HostServiceError.readOnlyDevice {
            isReadOnly = true
            return .failed
        } catch {
            if Self.isConnectionProblem(error) { isOnline = false }
            return .failed
        }
    }

    /// 收掉已結束的卡。
    public func dismiss(_ cardID: String) {
        board.dismiss(cardID)
    }

    private func observeOnce() async -> Bool {
        var wasLive = false
        do {
            // 四項一起讀完才一起公布,畫面不會看到只讀到一半的能力。
            let requests = await host.hostAdvertises(.agentRequests)
            let questions = await host.hostAdvertises(.agentQuestions)
            let denyReason = await host.hostAdvertises(.denyReason)
            let screen = await host.hostAdvertises(.screenRequests)
            (questionsAdvertised, denyReasonAdvertised, screenRequestsAdvertised) = (questions, denyReason, screen)
            requestsAdvertised = requests
            isReadOnly = try await host.isReadOnlyDevice()
            guard requestsAdvertised == true else { return false }
            let updates = try await host.subscribeToAgentRequests()
            isOnline = true
            for try await update in updates {
                board.apply(update)
                pruneDrafts()
                if case .snapshot = update {
                    isLive = true
                    wasLive = true
                }
            }
        } catch {
            if error is CancellationError { return wasLive }
        }
        if !Task.isCancelled {
            isOnline = false
            isLive = false
        }
        return wasLive
    }

    /// 草稿只留給還在等的提問;結束的、對帳後不見的都刪。
    private func pruneDrafts() {
        let awaitingIDs = Set(board.cards.filter(\.isAwaiting).map(\.id))
        cardModels = cardModels.filter { awaitingIDs.contains($0.key) }
        guard let draftStore else { return }
        for requestID in draftStore.storedRequestIDs() where !awaitingIDs.contains(requestID) {
            draftStore.delete(requestID: requestID)
        }
    }

    private static func isConnectionProblem(_ error: any Error) -> Bool {
        switch error as? HostServiceError {
        case .connectionLost, .unreachable, .hostServiceNotRunning, .notOnTailnet, .hostNotFound: true
        default: false
        }
    }
}
