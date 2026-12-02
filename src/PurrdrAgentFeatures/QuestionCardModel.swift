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
    }

    public private(set) var session: QuestionAnswerSession
    public private(set) var isSending = false
    public private(set) var failure: Failure?

    init(session: QuestionAnswerSession) {
        self.session = session
    }

    public var canEdit: Bool { true }
    public var canSend: Bool { true }
    public var offersDiscuss: Bool { true }

    public func tapOption(_ option: Int) async {}
    public func setCustomText(_ text: String) {}
    public func send() async {}
    public func discuss(note: String?) async {}
    public func cancel() async {}
}
