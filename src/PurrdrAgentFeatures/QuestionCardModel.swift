import Foundation
import Observation
import PurrdrCore

/// 一張提問卡的互動 model(#807):作答狀態、送出鎖、草稿隨改隨存。
@MainActor
@Observable
public final class QuestionCardModel {
    /// 送出沒成功時留給畫面的提示;草稿還在,不自動重送。
    public enum Failure: Equatable, Sendable {
        case sendFailed
        /// 主機說這題只能在終端機回答。
        case terminalOnly
        /// 畫面已變、這張請求過期:草稿還在,等主機送來新的請求。
        case screenChanged
        case requestChanged
        case rejected(String)
    }

    /// 能不能取消或跳過這題;其他對話來源只收回答(要停下來用聊天的停止)。
    public var offersCancel: Bool { requests?.source(forRequest: requestID) != .agentSource }

    public private(set) var session: QuestionAnswerSession
    public private(set) var isSending = false
    public private(set) var failure: Failure?

    @ObservationIgnored private let requestID: String
    @ObservationIgnored private weak var requests: AgentRequestsModel?

    init(session: QuestionAnswerSession, requestID: String, requests: AgentRequestsModel) {
        self.session = session
        self.requestID = requestID
        self.requests = requests
    }

    /// 還在等、不是唯讀、這題能在手機答、沒在送出、不是剛換上來:可以改草稿(離線也行)。
    public var canEdit: Bool {
        guard !isSending, let requests, requests.isAwaitingAnswerableQuestion(requestID), !requests.isAnswerHeld(requestID) else { return false }
        return requests.availability == .canAnswer || requests.availability == .offline
    }

    public var canSend: Bool { canEdit && requests?.availability == .canAnswer }

    /// 這個 Agent 有沒有「先討論」。
    public var offersDiscuss: Bool { requests?.question(forRequest: requestID)?.discussAvailable != false }

    public func tapOption(_ option: Int) async {
        guard canEdit else { return }
        let advance = session.tapOption(option)
        persist()
        if advance == .submit { await send() }
    }

    public func setCustomText(_ text: String) {
        guard canEdit else { return }
        session.setCustomText(text, of: session.step)
        persist()
    }

    public func next() {
        guard canEdit else { return }
        session.next()
        persist()
    }

    public func back() {
        guard canEdit else { return }
        session.back()
        persist()
    }

    public func jump(to step: Int) {
        guard canEdit else { return }
        session.jump(to: step)
        persist()
    }

    /// 整組送出;沒答完不送。
    public func send() async {
        guard canSend, session.canSendAnswer else { return }
        await submit(.answer, answers: session.answerItems(), note: nil)
    }

    public func discuss(note: String?) async {
        guard canSend, offersDiscuss else { return }
        await submit(.discuss, answers: session.discussItems(), note: note)
    }

    public func cancel() async {
        guard canSend, offersCancel else { return }
        await submit(.cancel, answers: [], note: nil)
    }

    private func submit(_ action: HostServiceProtocol.QuestionAction, answers: [HostServiceProtocol.QuestionAnswerItem], note: String?) async {
        guard let requests else { return }
        isSending = true
        failure = nil
        let outcome = await requests.answerQuestion(action, answers: answers, note: note, forRequest: requestID)
        isSending = false
        switch outcome {
        case .failed: failure = .sendFailed
        case .terminalOnly: failure = .terminalOnly
        case .screenChanged: failure = .screenChanged
        case .requestChanged: failure = .requestChanged
        case .rejected(let text): failure = .rejected(text)
        default: break
        }
    }

    private func persist() {
        requests?.saveDraft(session, forRequest: requestID)
    }
}
