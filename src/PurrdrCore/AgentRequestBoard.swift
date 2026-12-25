import Foundation

/// 主機推來的 Agent 請求變化(`agent_requests.subscribe` 的結果與推送)。
public enum AgentRequestUpdate: Sendable, Equatable {
    /// 訂閱當下還在等的請求。
    case snapshot([HostServiceProtocol.AgentRequest])
    case opened(HostServiceProtocol.AgentRequest)
    case closed(id: String, outcome: HostServiceProtocol.AgentRequestOutcome)
}

/// 權限請求的回答選擇。
public enum PermissionChoice: Sendable, Equatable {
    /// 附帶文字(拒絕理由、選項的補充)的字數上限,去掉前後空白後以 Unicode 純量計(purrdr.host `check_deny_message`)。
    public static let noteCharacterLimit = 2_000

    case allowOnce
    case deny
    /// 拒絕並附上理由(`welcome.features` 有 `deny_reason` 才送理由;主機收下後交給 Agent,Agent 依理由繼續這一輪,#900)。
    case denyWithReason(String)
    /// Claude 提供的選項(`PermissionOption.index`)。
    case option(Int)
    /// 能再輸入文字的選項(畫面來源的 `accepts_text`,例如「不,並告訴 Claude 該怎麼做」):選這一項並附上文字(`permission.answer` 的 `message`)。
    case optionWithText(Int, String)
}

/// 權限回答送達主機後的回執。
public struct PermissionAnswerReceipt: Sendable, Equatable {
    /// 帶理由拒絕時,理由有沒有送到 Agent(`permission.answer.result.message_delivered`;Codex 才會有)。`nil` 是主機沒說。
    public var reasonDelivered: Bool?
    /// 主機回報的結果(畫面來源與其他來源才有);`nil` 是 hook 的請求,收下即完成。
    public var outcome: HostServiceProtocol.PermissionAnswerOutcome?
    /// `answered_elsewhere` 時實際選的選項文字;來源說不出是哪一個時是 `nil`。
    public var actualOption: String?
    /// 畫面來源的請求:主機送鍵與確認的期限到了,沒有確認結果。
    public var timedOut: Bool { outcome == .timedOut }

    public init(reasonDelivered: Bool? = nil, outcome: HostServiceProtocol.PermissionAnswerOutcome? = nil, actualOption: String? = nil) {
        self.reasonDelivered = reasonDelivered
        self.outcome = outcome
        self.actualOption = actualOption
    }

    public init(result: HostServiceProtocol.PermissionAnswerResult) {
        self.init(reasonDelivered: result.messageDelivered, outcome: result.outcome, actualOption: result.actualOption)
    }
}

/// 回答請求時主機已不在等。
public enum AgentRequestError: Error, Equatable, Sendable {
    case gone
    /// 題目只能在終端機回答(`agent_request_terminal_only`);請求仍在等。
    case terminalOnly
    /// 主機拒收拒絕理由(`invalid_message`:去空白後超過 2000 個字元);請求仍在等,可以改用短一點的理由再答。
    case reasonRejected
    /// 請求已換成新的版本(`agent_request_changed`),這次的回答沒有生效;新的請求由主機推來。
    case changed
}

/// 能收 Agent 請求、回答權限的主機服務連線。
public protocol AgentRequestHosting: Sendable {
    func isReadOnlyDevice() async throws -> Bool
    /// 主機有沒有宣告這項能力(`HostConnection.hostAdvertises` 同一個入口);連上前或不知道是 `nil`。
    func hostAdvertises(_ feature: HostServiceFeature) async -> Bool?
    func subscribeToAgentRequests() async throws -> AsyncThrowingStream<AgentRequestUpdate, any Error>
    /// 目前在等的請求(只讀一次;回答結果不明時向主機要最新狀態)。
    func pendingAgentRequests() async throws -> [HostServiceProtocol.AgentRequest]
    func answerPermission(agentRequestID: String, choice: PermissionChoice) async throws -> PermissionAnswerReceipt
    /// 回答提問(`question.answer`)。請求已結束丟 `AgentRequestError.gone`;結果以對話紀錄為準。
    func answerQuestion(
        agentRequestID: String, action: HostServiceProtocol.QuestionAction,
        answers: [HostServiceProtocol.QuestionAnswerItem], note: String?
    ) async throws -> HostServiceProtocol.QuestionAnswerResult
}

extension AgentRequestHosting {
    public func pendingAgentRequests() async throws -> [HostServiceProtocol.AgentRequest] {
        // 訂閱的第一項就是目前的清單;拿到就放掉串流(連帶退訂)。
        for try await update in try await subscribeToAgentRequests() {
            if case .snapshot(let pending) = update { return pending }
        }
        throw HostServiceError.unexpectedResponse
    }
}

/// 請求結束後卡片的結果。
public enum AgentRequestResolution: Sendable, Equatable {
    case answered
    case answeredOnTerminal
    /// 已拒絕,但帶的理由沒送到 Agent(#900)。
    case deniedReasonNotDelivered
    /// 提問在這支裝置送出後,對話紀錄顯示實際答案與送出的不同(別處先答)。
    case answeredElsewhere(actual: [HostServiceProtocol.QuestionActualAnswer])
    /// 核准在這次之前已經有別的回答,這次沒有生效;`option` 是實際選的。
    case permissionAnsweredElsewhere(option: String?)
    case timedOut
    /// 沒有人回答,Agent 就不再等了。
    case gone
    /// 這支裝置回答了,但 Agent 已經不等(來不及);或送出後不知道結果、主機說不再等了。
    case answerMissed
    case unconfirmed

    /// 結束後要不要顯示帶結果的卡。已回答(自己答的或在主機上答的)與沒人回答、Agent 就不再等了的,不用回覆、也沒有什麼要說,直接收掉;
    /// 這支裝置的回答沒生效或沒送到的(別處先答且答案不同、理由沒送到、來不及、逾時、無法確認)先顯示說明,看過就收掉。
    public var showsResult: Bool {
        switch self {
        case .answered, .answeredOnTerminal, .gone: false
        case .deniedReasonNotDelivered, .answeredElsewhere, .permissionAnsweredElsewhere, .timedOut, .answerMissed, .unconfirmed: true
        }
    }

    init(outcome: HostServiceProtocol.AgentRequestOutcome) {
        switch outcome {
        case .answered: self = .answered
        case .answeredOnTerminal: self = .answeredOnTerminal
        case .timedOut: self = .timedOut
        case .unconfirmed: self = .unconfirmed
        case .gone, .unrecognized: self = .gone
        }
    }
}

/// 一張請求卡:請求本身與結束後的結果(還在等是 `nil`)。
public struct AgentRequestCard: Sendable, Equatable, Identifiable {
    public var request: HostServiceProtocol.AgentRequest
    public var resolution: AgentRequestResolution?
    /// 這支裝置的回答結果不明(`.unconfirmed`),等主機最新的清單:仍在等就重新打開,不在了就收掉。
    public fileprivate(set) var awaitsHostState = false
    /// 還不知道結果時使用者就關掉說明:先藏起來,主機說仍在等才重新出現。
    fileprivate var isHidden = false
    public var id: String { request.agentRequestId }

    public init(request: HostServiceProtocol.AgentRequest, resolution: AgentRequestResolution? = nil) {
        self.request = request
        self.resolution = resolution
    }
    public var isAwaiting: Bool { resolution == nil }
    /// 已經有定論:不在等,也不用再等主機的清單。
    public var isSettled: Bool { !isAwaiting && !awaitsHostState }
    /// 卡片要不要出現在對話裡:還在等,或結束了但有結果要說明(`AgentRequestResolution.showsResult`)。
    public var isVisible: Bool { !isHidden && (resolution?.showsResult ?? true) }
}

/// 這支裝置能不能回答。
public enum AgentRequestAvailability: Sendable, Equatable {
    case canAnswer
    case offline
    case readOnly
    /// 主機服務沒宣告 `agent_requests`:不顯示卡片。
    case unsupported

    /// 只看主機服務的能力、唯讀與連線,不看 Agent 種類。
    /// `requestsAdvertised` 是 `hostAdvertises(.agentRequests)`:`nil` 是還不知道(視同沒有卡片,但呼叫端不提示更新)。
    public static func resolve(requestsAdvertised: Bool?, isReadOnly: Bool, isOnline: Bool) -> AgentRequestAvailability {
        guard requestsAdvertised == true else { return .unsupported }
        if !isOnline { return .offline }
        return isReadOnly ? .readOnly : .canAnswer
    }
}

/// 一台主機目前的請求卡(純狀態)。
public struct AgentRequestBoard: Sendable, Equatable {
    public private(set) var cards: [AgentRequestCard] = []

    /// 已結束的卡最多留幾張(其餘最舊的丟掉)。
    private static let resolvedLimit = 20

    public init() {}

    public mutating func apply(_ update: AgentRequestUpdate) {
        switch update {
        case .snapshot(let pending):
            let pendingIDs = Set(pending.map(\.agentRequestId))
            for index in cards.indices where cards[index].isAwaiting && !pendingIDs.contains(cards[index].id) {
                cards[index].resolution = .gone
            }
            reconcileUnknownOutcomes(pending: pending)
            for request in pending { open(request) }
        case .opened(let request):
            open(request)
        case .closed(let id, let outcome):
            guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
            // 這支裝置送出後已拿到實際答案,之後的結束通知不蓋掉它。
            switch cards[index].resolution {
            case .answeredElsewhere, .permissionAnsweredElsewhere: return
            default: break
            }
            var incoming = AgentRequestResolution(outcome: outcome)
            if incoming == .gone {
                if cards[index].awaitsHostState {
                    // 這支裝置答過、不知道有沒有生效:要說明,不能悄悄收掉。
                    incoming = .answerMissed
                } else if cards[index].resolution?.showsResult == true {
                    return
                }
            }
            // 已回答而收掉的卡,重複或同義的結束通知(已回答、在電腦上答了、Agent 不再等)不讓它再冒出來;
            // 逾時與無法確認表示答案可能沒生效,使用者要知道,照常升級成要顯示的結果。
            if let resolved = cards[index].resolution, !resolved.showsResult {
                switch incoming {
                case .answered, .answeredOnTerminal, .gone: return
                default: break
                }
            }
            cards[index].resolution = incoming
            if cards[index].awaitsHostState { settleUnknown(id) }
        }
        trimResolved()
    }

    /// 這支裝置自己答了。主機之後的結束通知以主機為準。
    public mutating func markAnswered(_ id: String) {
        guard let index = cards.firstIndex(where: { $0.id == id }), cards[index].isAwaiting else { return }
        cards[index].resolution = .answered
    }

    /// 這支裝置送出回答後拿到的結果。主機收掉卡片的通知可能比回覆早到,回覆說得比較清楚,照樣採用。
    public mutating func markResolved(_ id: String, as resolution: AgentRequestResolution) {
        guard let index = cards.firstIndex(where: { $0.id == id }), cards[index].resolution?.showsResult != true else { return }
        cards[index].resolution = resolution
    }

    /// 這支裝置的回答送到時 Agent 已經不等了。主機先說清楚是誰答的,就以主機為準。
    public mutating func markAnswerMissed(_ id: String) {
        guard let index = cards.firstIndex(where: { $0.id == id }), cards[index].isAwaiting || cards[index].resolution == .gone else { return }
        cards[index].resolution = .answerMissed
    }

    /// 回答可能已寫出、沒收到回覆。主機的結束通知比這個早到時以主機為準。
    public mutating func markOutcomeUnknown(_ id: String) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        // 主機已經說不再等,這時才知道這支裝置答過。
        if cards[index].resolution == .gone { return markAnswerMissed(id) }
        guard cards[index].isAwaiting else { return }
        cards[index].resolution = .unconfirmed
        cards[index].awaitsHostState = true
    }

    /// 只處理結果不明的卡:主機仍在等就重新打開;不在了、又分不出是答到了還是逾時,就說來不及(不說已回答)。
    /// 別的卡不動,所以晚到的清單不會蓋掉之後才推來的請求。
    public mutating func reconcileUnknownOutcomes(pending: [HostServiceProtocol.AgentRequest]) {
        let pendingIDs = Set(pending.map(\.agentRequestId))
        for id in cards.filter(\.awaitsHostState).map(\.id) {
            guard let index = cards.firstIndex(where: { $0.id == id }) else { continue }
            if pendingIDs.contains(id) {
                cards[index].resolution = nil
                cards[index].awaitsHostState = false
                cards[index].isHidden = false
            } else {
                cards[index].resolution = .answerMissed
                settleUnknown(id)
            }
        }
    }

    /// 結果不明的卡有定論了。同一個 Pane 已經有更新的請求時,它的說明沒有用了,直接拿掉(免得新卡收掉後又冒出來)。
    private mutating func settleUnknown(_ id: String) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[index].awaitsHostState = false
        let paneID = cards[index].request.paneId
        if cards[(index + 1)...].contains(where: { $0.request.paneId == paneID }) || cards[index].isHidden { cards.remove(at: index) }
    }

    /// 使用者關掉說明(或看過了自動收掉)。
    public mutating func dismiss(_ id: String) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        if cards[index].awaitsHostState { cards[index].isHidden = true } else { cards.remove(at: index) }
    }

    /// 這個 Pane 最新、要顯示的一張卡(已回答而收掉的不算,但仍留在 `cards` 記住識別碼,晚到的事件不會讓它重新出現)。
    public func card(forPane paneID: String) -> AgentRequestCard? {
        let pane = cards.filter { $0.request.paneId == paneID }
        // 結果不明的舊卡被更新的請求蓋過就不再顯示。
        return pane.last { $0.isVisible && (!$0.awaitsHostState || $0.id == pane.last?.id) }
    }

    private mutating func open(_ request: HostServiceProtocol.AgentRequest) {
        if let index = cards.firstIndex(where: { $0.id == request.agentRequestId }) {
            if cards[index].isAwaiting { cards[index].request = request }
            return
        }
        // 同一個 Pane 有新請求,舊的已結束卡就沒必要留著。
        cards.removeAll { $0.request.paneId == request.paneId && $0.isSettled }
        cards.append(AgentRequestCard(request: request, resolution: nil))
    }

    private mutating func trimResolved() {
        let resolvedCount = cards.count { !$0.isAwaiting }
        guard resolvedCount > Self.resolvedLimit else { return }
        var toDrop = resolvedCount - Self.resolvedLimit
        cards.removeAll { card in
            guard toDrop > 0, !card.isAwaiting else { return false }
            toDrop -= 1
            return true
        }
    }
}
