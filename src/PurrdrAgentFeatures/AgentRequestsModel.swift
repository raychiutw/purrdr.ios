import Foundation
import Observation
import PurrdrCore

/// 核准卡上打到一半的回答,和它要回答的那張請求是同一個值:換了請求,展開的欄位與選項清掉,文字留著可再用。
public struct PermissionAnswerDraft: Equatable, Sendable {
    public enum Writing: Equatable, Sendable {
        case denyReason
        case option(Int)
    }

    public let requestID: String
    public var writing: Writing?
    public var reason: String
    public var optionNote: String

    public init(requestID: String, writing: Writing? = nil, reason: String = "", optionNote: String = "") {
        self.requestID = requestID
        self.writing = writing
        self.reason = reason
        self.optionNote = optionNote
    }
}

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
        /// 答案可能已經寫出、沒收到回覆(`HostRequestOutcomeUnknown`):不自動重送,等重連後主機的清單。
        case unconfirmed
        /// 這次之前已經有別的回答,這次沒有生效。
        case answeredElsewhere
        /// 請求已換成新的版本,什麼都沒生效;等主機送來新的。
        case requestChanged
        /// 這張核准的放行選項收起來了(`ApprovalRestriction`),放行的回答什麼都不送。
        case approvalWithheld
        /// 這張請求剛出現或剛換上來(`answerHold`),什麼都沒送。
        case tooSoon
        /// 主機或來源明確拒收,附白話說明。
        case rejected(String)
        case failed
    }

    public private(set) var board = AgentRequestBoard() {
        didSet { holdAnswers(replacing: oldValue) }
    }
    /// 剛出現或剛換上來、還不收回答的請求;值是第幾次擋,只有最後一次的計時能放行。
    private var heldRequests: [String: Int] = [:]
    /// 測試接點:還沒跑完的放行計時,以第幾次擋為鍵。
    @ObservationIgnored package private(set) var holdTimers: [Int: Task<Void, Never>] = [:]
    private var isAssistiveControlActive = false
    @ObservationIgnored private var holdCount = 0
    /// 每個 Pane 上次擺在卡片位置的請求:換成別的才重新擋,同一個請求只是更新狀態不算。
    @ObservationIgnored private var frontRequestIDs: [String: String] = [:]
    @ObservationIgnored private let answerHoldSleep: Sleep?
    /// 主機宣告了哪些能力(`hostAdvertises`):`nil` 是還不知道,不提示更新也不擋。
    public private(set) var capabilities = AdvertisedCapabilities()
    public var requestsAdvertised: Bool? { capabilities[.agentRequests] }
    public private(set) var isReadOnly = false
    public private(set) var isOnline = true
    /// 訂閱成立、第一份清單已套用。
    public private(set) var isLive = false

    @ObservationIgnored private let host: any AgentRequestHosting
    @ObservationIgnored private let draftStore: (any QuestionDraftStoring)?
    @ObservationIgnored private var cardModels: [String: QuestionCardModel] = [:]
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored package private(set) var refreshing: Task<Void, Never>?
    /// 答成功時給一次觸覺與 VoiceOver 公告:卡片收掉後對話紀錄要過一會兒才出現,不能看起來像沒送出。
    @ObservationIgnored private let haptics: @MainActor () -> any Haptics
    @ObservationIgnored private let announceSent: @MainActor () -> Void
    @ObservationIgnored private var confirmedRequestIDs: Set<String> = []
    /// 主機說「無法確認有沒有生效」、而且之後沒有再答過的請求。
    private var unprovenRequestIDs: Set<String> = []
    /// 每個 Pane 打到一半的回答(`PermissionAnswerDraft` 自己帶著請求識別碼)。
    private var permissionDrafts: [String: PermissionAnswerDraft] = [:]

    /// 有接草稿存放(正式組合要有:app 重開後提問草稿還在)。
    package var hasDraftStore: Bool { draftStore != nil }

    /// 這台主機的詳細頁連結(`purrdr://settings/host/<id>`):舊主機的提示接到那裡(主機服務區塊與更新說明);Demo 沒有。
    @ObservationIgnored package let hostSettingsURL: URL?

    public init(
        host: any AgentRequestHosting, draftStore: (any QuestionDraftStoring)? = nil, hostSettingsURL: URL? = nil,
        haptics: @escaping @MainActor () -> any Haptics = { SilentHaptics() }, announceSent: @escaping @MainActor () -> Void = {},
        answerHoldSleep: Sleep? = nil
    ) {
        self.answerHoldSleep = answerHoldSleep
        self.host = host
        self.draftStore = draftStore
        self.hostSettingsURL = hostSettingsURL
        self.haptics = haptics
        self.announceSent = announceSent
    }

    /// 請求剛出現或剛換上來之後,這麼久之內不收回答(#1705):手指正要按舊卡時不會按到新的。
    public nonisolated static let answerHold: Duration = .milliseconds(700)
    /// 有接時鐘(正式組合要有);沒接就不擋。
    package var holdsNewRequests: Bool { answerHoldSleep != nil }

    public func isAnswerHeld(_ requestID: String) -> Bool {
        !isAssistiveControlActive && heldRequests[requestID] != nil
    }

    /// VoiceOver 或切換控制開著時不擋:它們是先移到目標再啟動,不會按到剛換上來的東西。狀態由畫面告知。
    public func setAssistiveControlActive(_ active: Bool) {
        guard isAssistiveControlActive != active else { return }
        isAssistiveControlActive = active
    }

    /// 看板改變後找出要擋的請求:新出現的,以及某個 Pane 的卡片位置換成另一個的(含舊卡露出來)。
    private func holdAnswers(replacing old: AgentRequestBoard) {
        guard answerHoldSleep != nil else { return }
        let known = Set(old.cards.map(\.id))
        var arrived = Set(board.cards.filter { $0.isAwaiting && !known.contains($0.id) }.map(\.id))
        for paneID in Set(board.cards.map(\.request.paneId)) {
            guard let front = frontCard(forPane: paneID), frontRequestIDs[paneID] != front.id else { continue }
            frontRequestIDs[paneID] = front.id
            if front.isAwaiting { arrived.insert(front.id) }
        }
        for requestID in arrived { hold(requestID) }
    }

    private func hold(_ requestID: String) {
        guard let sleep = answerHoldSleep else { return }
        holdCount += 1
        let generation = holdCount
        heldRequests[requestID] = generation
        holdTimers[generation] = Task { [weak self] in
            try? await sleep(Self.answerHold)
            guard let self else { return }
            holdTimers[generation] = nil
            guard heldRequests[requestID] == generation else { return }
            heldRequests[requestID] = nil
        }
    }

    /// 主機服務能收發提問(`agent_questions`);沒有就只能到終端機回答。
    public var supportsQuestions: Bool { capabilities[.agentQuestions] == true }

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

    /// 這個 Pane 擺在卡片位置的那一張:等回答的提問優先,否則最新要顯示的一張。畫面與「換上來先不收回答」用同一個。
    public func frontCard(forPane paneID: String) -> AgentRequestCard? {
        awaitingQuestionCard(forPane: paneID) ?? card(forPane: paneID)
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

    /// 這張核准能不能允許(`ApprovalRestriction`);卡片與 `answer` 都用這一個,兩邊一致。
    public func restriction(
        _ permission: HostServiceProtocol.PermissionContent, source: HostServiceProtocol.AgentRequestSource?
    ) -> ApprovalRestriction {
        ApprovalRestriction(permission, source: source, advertisesCompleteness: capabilities[.approvalCompleteness])
    }

    /// 主機沒宣告 `screen_requests`:沒有 hook 的 Pane 不會有結構化請求,只能到終端機回答。
    /// 能力還沒讀到(離線、剛開)時不提示;讀到了而沒有 `screen_requests`(含連 `agent_requests` 都沒有的舊主機)才提示。
    public var needsScreenRequestsUpdate: Bool { capabilities[.screenRequests] == false }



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
    public static let denyReasonCharacterLimit = PermissionChoice.noteCharacterLimit

    /// 主機服務能收拒絕理由(`deny_reason`);沒有就不顯示說明欄,照舊拒絕。
    public var supportsDenyReason: Bool { capabilities[.denyReason] == true }

    /// 這台主機還不能收拒絕理由、而且現在能答:核准卡提示更新主機服務(唯讀與離線不顯示)。
    public var showsDenyReasonUpdateHint: Bool { availability == .canAnswer && !supportsDenyReason }

    /// 輸入列送出的文字可以當拒絕理由的那張核准卡(#976):這個 Pane 的核准還在等、這支裝置現在能答(不是唯讀、離線)、
    /// 主機有宣告 `deny_reason`。其中一項不成立就是 `nil`,輸入列維持一般送出。
    public func denyReasonCard(forPane paneID: String) -> AgentRequestCard? {
        guard availability == .canAnswer, supportsDenyReason,
            let card = board.card(forPane: paneID), card.isAwaiting, card.request.kind == .permission,
            card.request.permission?.takesDenyReason(source: card.request.source) != false
        else { return nil }
        return card
    }

    /// 提示更新主機服務時附的連結:只在提示出現時才有(`showsDenyReasonUpdateHint`),沒有主機頁就是 `nil`。
    package var denyReasonUpdateLink: URL? { showsDenyReasonUpdateHint ? hostSettingsURL : nil }

    /// 舊主機的提醒(看不到要允許什麼)附的更新連結。
    package func warningUpdateLink(for restriction: ApprovalRestriction) -> URL? {
        restriction.reasons.contains(.hostOutdated) ? hostSettingsURL : nil
    }

    /// 拒絕理由提示附的更新連結:卡片上面已經有同一個連結就不再放。
    package func denyReasonUpdateLink(for restriction: ApprovalRestriction) -> URL? {
        warningUpdateLink(for: restriction) == nil ? denyReasonUpdateLink : nil
    }

    /// 這張核准卡打到一半的回答。同一個 Pane 上一張卡留下的只有文字可再用,展開的欄位與選的選項不帶過來。
    public func permissionDraft(for card: AgentRequestCard) -> PermissionAnswerDraft {
        let stored = permissionDrafts[card.request.paneId]
        if let stored, stored.requestID == card.id { return stored }
        return PermissionAnswerDraft(requestID: card.id, reason: stored?.reason ?? "", optionNote: stored?.optionNote ?? "")
    }

    /// 已經不在等的卡(畫面上的舊卡晚到的寫入)寫不進來。
    public func savePermissionDraft(_ draft: PermissionAnswerDraft, for card: AgentRequestCard) {
        guard draft.requestID == card.id, board.cards.contains(where: { $0.id == card.id && $0.isAwaiting }) else { return }
        permissionDrafts[card.request.paneId] = draft
    }

    public func answer(_ choice: PermissionChoice, forPane paneID: String, requestID: String? = nil) async -> AnswerOutcome {
        // `requestID`:畫面上看到、要回答的那一張。只答它,不會落到同一個 Pane 後來的請求上。
        let target = requestID.map { id in board.cards.first { $0.id == id && $0.request.paneId == paneID } } ?? board.card(forPane: paneID)
        guard let card = target, card.isAwaiting else {
            return requestID != nil && board.card(forPane: paneID)?.isAwaiting == true ? .requestChanged : .ended
        }
        let current = availability
        guard current == .canAnswer else { return .blocked(current) }
        guard !isAnswerHeld(card.id) else { return .tooSoon }
        if let permission = card.request.permission, !restriction(permission, source: card.request.source).permits(choice) {
            return .approvalWithheld
        }
        var choice = choice
        var carriesReason = false
        let denyOption = card.request.permission?.denyOptionTakingText
        // 其他對話來源不收固定的「拒絕」:理由要走能附文字的拒絕選項。
        if case .denyWithReason(let text) = choice, card.request.source == .agentSource {
            guard let denyOption else { return .failed }
            choice = .optionWithText(denyOption.index, text)
        }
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
            // 「主機收不收文字」暫借 `deny_reason` 判斷:主機目前只在 deny 時用 message,非拒絕選項的文字由主機端 purrdr.host#363 處理,app 照現在的做法送。
            let note = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if note.isEmpty || !supportsDenyReason {
                choice = .option(index)
            } else {
                guard note.unicodeScalars.count <= Self.denyReasonCharacterLimit else { return .reasonTooLong }
                let findings = SecretDetection.scan(note)
                guard findings.isEmpty else { return .secretDetected(findings) }
                choice = .optionWithText(index, note)
                carriesReason = card.request.source == .agentSource && card.request.permission?.options.contains { $0.index == index && $0.semantic == .deny } == true
            }
        }
        unprovenRequestIDs.remove(card.id)
        do {
            let receipt = try await host.answerPermission(agentRequestID: card.id, choice: choice)
            switch receipt.outcome {
            case .timedOut:
                // 畫面來源:主機送鍵與確認的期限到了,沒有確認結果。回答不自動重送,卡片留下「請到終端機確認」。
                board.apply(.closed(id: card.id, outcome: .unconfirmed))
                return .timedOut
            case .unconfirmed, .unrecognized:
                markUnproven(card.id)
                return .unconfirmed
            case .answeredElsewhere:
                board.markResolved(card.id, as: .permissionAnsweredElsewhere(option: receipt.actualOption))
                return .answeredElsewhere
            case nil, .delivered, .accepted:
                break
            }
            if permissionDrafts[paneID]?.requestID == card.id { permissionDrafts[paneID] = nil }
            if carriesReason && receipt.reasonDelivered == false {
                board.markResolved(card.id, as: .deniedReasonNotDelivered)
                return .sentReasonNotDelivered
            }
            board.markAnswered(card.id)
            confirmSent(card.id)
            return .sent
        } catch AgentRequestError.gone {
            board.markAnswerMissed(card.id)
            return .ended
        } catch AgentRequestError.terminalOnly {
            return .terminalOnly
        } catch AgentRequestError.reasonRejected {
            return .reasonTooLong
        } catch HostServiceError.paneChanged {
            return .screenChanged
        } catch AgentRequestError.changed {
            return .requestChanged
        } catch HostServiceError.readOnlyDevice {
            isReadOnly = true
            return .failed
        } catch let unknown as HostRequestOutcomeUnknown {
            markOutcomeUnknown(card.id, cause: unknown.cause)
            return .unconfirmed
        } catch {
            if let text = Self.rejection(error) { return .rejected(text) }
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
        case requestChanged
        /// 這張請求剛出現或剛換上來,什麼都沒送;草稿留著。
        case tooSoon
        case rejected(String)
        case failed
    }

    /// 主機回「無法確認」而請求又回到等待中:告訴使用者上次不知道有沒有生效,還可以再答。
    public func isAnswerUnproven(_ requestID: String) -> Bool {
        unprovenRequestIDs.contains(requestID) && board.cards.contains { $0.id == requestID && $0.isAwaiting }
    }

    /// 提問或核准是哪裡來的。
    func source(forRequest requestID: String) -> HostServiceProtocol.AgentRequestSource? {
        board.cards.first { $0.id == requestID }?.request.source
    }

    public func answerQuestion(
        _ action: HostServiceProtocol.QuestionAction, answers: [HostServiceProtocol.QuestionAnswerItem] = [], note: String? = nil,
        forRequest requestID: String
    ) async -> QuestionOutcome {
        guard let card = board.cards.first(where: { $0.id == requestID }), card.isAwaiting, let question = card.request.question else { return .ended }
        let current = availability
        guard current == .canAnswer else { return .blocked(current) }
        if question.terminalOnly == true { return .terminalOnly }
        guard !isAnswerHeld(requestID) else { return .tooSoon }
        unprovenRequestIDs.remove(requestID)
        do {
            let result = try await host.answerQuestion(agentRequestID: requestID, action: action, answers: answers, note: note)
            defer { pruneDrafts() }
            switch result.outcome {
            case .adopted, .accepted:
                board.markAnswered(requestID)
                // 取消與先討論不是送出答案。
                if action == .answer { confirmSent(requestID) }
                return .adopted
            case .answeredElsewhere:
                let actual = result.actualAnswers ?? []
                board.markResolved(requestID, as: .answeredElsewhere(actual: actual))
                return .answeredElsewhere(actual)
            case .gone:
                board.markAnswerMissed(requestID)
                return .gone
            case .unconfirmed where card.request.source == .agentSource, .unrecognized where card.request.source == .agentSource:
                // 主機沒有收掉這張請求:重讀清單,還在就能再答(草稿留著)。
                markUnproven(requestID)
                return .unconfirmed(leftoverInput: result.leftoverInput == true)
            case .unconfirmed, .unrecognized, .timedOut:
                board.apply(.closed(id: requestID, outcome: .unconfirmed))
                return .unconfirmed(leftoverInput: result.leftoverInput == true)
            }
        } catch AgentRequestError.gone {
            board.markAnswerMissed(requestID)
            pruneDrafts()
            return .ended
        } catch AgentRequestError.terminalOnly {
            return .terminalOnly
        } catch HostServiceError.paneChanged {
            return .screenChanged
        } catch AgentRequestError.changed {
            return .requestChanged
        } catch HostServiceError.readOnlyDevice {
            isReadOnly = true
            return .failed
        } catch let unknown as HostRequestOutcomeUnknown {
            markOutcomeUnknown(requestID, cause: unknown.cause)
            return .unconfirmed(leftoverInput: false)
        } catch {
            if let text = Self.rejection(error) { return .rejected(text) }
            if Self.isConnectionProblem(error) { isOnline = false }
            return .failed
        }
    }

    /// 主機明確沒做(來源不能用、拒收)時給使用者的白話說明;其他錯誤是 `nil`。
    private static func rejection(_ error: any Error) -> String? {
        switch error {
        case HostServiceError.agentSourceUnavailable: HostErrorText.message(for: error)
        case HerdrError.herdr(let code, _) where HerdrError.actionNotDoneCodes.contains(code): HostErrorText.message(for: error)
        default: nil
        }
    }

    private func markUnproven(_ requestID: String) {
        unprovenRequestIDs.insert(requestID)
        markOutcomeUnknown(requestID, cause: nil)
    }

    /// 回答可能已寫出、沒收到回覆:卡片顯示無法確認,不自動重送;重新訂閱後依主機的清單更新。
    private func markOutcomeUnknown(_ requestID: String, cause: (any Error)?) {
        board.markOutcomeUnknown(requestID)
        if let cause, Self.isConnectionProblem(cause) { isOnline = false }
        refreshing = Task { await self.refreshUnknownOutcomes() }
    }

    /// 向主機要一次最新清單(逾時但沒斷線時不會重新訂閱)。只讀一次;讀不到就等下次訂閱的清單。
    private func refreshUnknownOutcomes() async {
        guard let pending = try? await host.pendingAgentRequests() else { return }
        board.reconcileUnknownOutcomes(pending: pending)
        if isLive { isOnline = true }
        pruneDrafts()
    }

    /// 答案或核准／拒絕真的送出了:卡片收掉,以觸覺與 VoiceOver 公告告訴使用者。同一個請求只確認一次
    /// (主機的結束通知可能比回覆早到,所以不看卡片狀態)。
    private func confirmSent(_ requestID: String) {
        guard confirmedRequestIDs.insert(requestID).inserted else { return }
        haptics().play(.success)
        announceSent()
    }

    /// 收掉已結束的卡。
    public func dismiss(_ cardID: String) {
        board.dismiss(cardID)
    }

    /// 結束的說明在畫面上顯示多久後自動消失。
    package nonisolated static let resultDuration: Duration = .seconds(5)

    /// 結束的說明看過就收掉。畫面在卡片看得到時呼叫;離開畫面會取消,下次看到再重新計時,所以不會沒看到就不見。
    /// 還在等、或還不知道結果的卡不收。
    package func dismissAfterShown(_ cardID: String, sleep: Sleep = Sleeping.task) async {
        func isSettled() -> Bool { board.cards.contains { $0.id == cardID && $0.isSettled } }
        guard isSettled() else { return }
        do { try await sleep(Self.resultDuration) } catch { return }
        if isSettled() { dismiss(cardID) }
    }

    private func observeOnce() async -> Bool {
        var wasLive = false
        do {
            // 一次讀完、合併(讀不到的保留舊值)、一次指派:畫面不會看到只讀到一半或被洗成未知的能力。
            capabilities = await capabilities.reading(
                [.agentRequests, .agentQuestions, .denyReason, .screenRequests, .approvalCompleteness], from: host.hostAdvertises)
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

    /// 草稿只留給還在等(含結果不明、等主機清單)的提問;結束的、對帳後不見的都刪。
    private func pruneDrafts() {
        let awaitingIDs = Set(board.cards.filter { !$0.isSettled }.map(\.id))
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
