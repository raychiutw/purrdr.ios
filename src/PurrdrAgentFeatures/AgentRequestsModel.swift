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
        /// 沒有送出:這支裝置現在不能答(唯讀、離線、主機服務不支援),也不排隊。
        case blocked(AgentRequestAvailability)
        /// 送出時請求已結束(或根本沒有這張卡)。
        case ended
        case failed
    }

    public private(set) var board = AgentRequestBoard()
    public private(set) var features: [String]?
    public private(set) var isReadOnly = false
    public private(set) var isOnline = true
    /// 訂閱成立、第一份清單已套用。
    public private(set) var isLive = false

    @ObservationIgnored private let host: any AgentRequestHosting
    @ObservationIgnored private let draftStore: (any QuestionDraftStoring)?
    @ObservationIgnored private var isRunning = false

    public init(host: any AgentRequestHosting, draftStore: (any QuestionDraftStoring)? = nil) {
        self.host = host
        self.draftStore = draftStore
    }

    public var supportsQuestions: Bool { false }

    public func blocksMessageSending(paneID: String) -> Bool { false }

    public var availability: AgentRequestAvailability {
        AgentRequestAvailability.resolve(features: features, isReadOnly: isReadOnly, isOnline: isOnline)
    }

    /// 這個 Pane 的卡;主機服務不支援時沒有卡。
    public func card(forPane paneID: String) -> AgentRequestCard? {
        availability == .unsupported ? nil : board.card(forPane: paneID)
    }

    /// 這個 Pane 的畫面讀出的核准提示是否該隱藏(卡片還在等)。
    public func suppressesScreenPrompt(paneID: String) -> Bool {
        availability != .unsupported && board.suppressesScreenPrompt(paneID: paneID)
    }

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
            if Task.isCancelled || (features != nil && availability == .unsupported) { return }
            delay = wasLive ? .seconds(1) : min(delay * 2, .seconds(30))
            do { try await sleep(delay) } catch { return }
        }
    }

    public func answer(_ choice: PermissionChoice, forPane paneID: String) async -> AnswerOutcome {
        guard let card = board.card(forPane: paneID), card.isAwaiting else { return .ended }
        let current = availability
        guard current == .canAnswer else { return .blocked(current) }
        do {
            try await host.answerPermission(agentRequestID: card.id, choice: choice)
            board.markAnswered(card.id)
            return .sent
        } catch AgentRequestError.gone {
            board.apply(.closed(id: card.id, outcome: .gone))
            return .ended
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
        case failed
    }

    public func answerQuestion(
        _ action: HostServiceProtocol.QuestionAction, answers: [HostServiceProtocol.QuestionAnswerItem] = [], note: String? = nil,
        forRequest requestID: String
    ) async -> QuestionOutcome {
        .failed
    }

    /// 收掉已結束的卡。
    public func dismiss(_ cardID: String) {
        board.dismiss(cardID)
    }

    private func observeOnce() async -> Bool {
        var wasLive = false
        do {
            let hostFeatures = try await host.hostFeatures()
            features = hostFeatures
            isReadOnly = try await host.isReadOnlyDevice()
            guard hostFeatures.contains("agent_requests") else { return false }
            let updates = try await host.subscribeToAgentRequests()
            isOnline = true
            for try await update in updates {
                board.apply(update)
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

    private static func isConnectionProblem(_ error: any Error) -> Bool {
        switch error as? HostServiceError {
        case .connectionLost, .unreachable, .hostServiceNotRunning, .notOnTailnet, .hostNotFound: true
        default: false
        }
    }
}
