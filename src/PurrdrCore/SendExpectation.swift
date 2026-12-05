import Foundation

/// 送出前要主機比對的對象(#304、raychiutw/purrdr.host#29):app 看到的 Agent session。
///
/// 主機服務(0.7.0 起，`HostServiceFeature.sendExpectations`)在送出前比對，不符就不送、回 `pane_changed`
/// (`HostServiceError.paneChanged`)。SSH 主機沒有這一步：herdr 請求不帶這個欄位，對象由送出前重讀的 snapshot 確認。
/// 不比對畫面：主機讀可見畫面不帶 `lines`，與 app 讀的行數不同時指紋必不相符。
public struct SendExpectation: Sendable, Equatable {
    /// herdr 回報的 `agent_session` 值(`Agent.sessionID`)。
    public var session: String?
    /// 這次送出的身分(送出識別碼與「已送達」通知,#892);只有 `agent.prompt` 用,不屬於比對,`isEmpty` 不看它。
    public var submission: PromptSubmission?

    public init(session: String? = nil, submission: PromptSubmission? = nil) {
        self.session = session
        self.submission = submission
    }

    public static func == (lhs: SendExpectation, rhs: SendExpectation) -> Bool {
        lhs.session == rhs.session && lhs.submission?.idempotencyKey == rhs.submission?.idempotencyKey
    }

    /// 什麼都不比對。
    public static let none = SendExpectation()

    public var isEmpty: Bool { session == nil }

    private enum WireKey: String, CodingKey {
        case session = "expected_session"
    }

    /// 把比對欄位(`expected_session`)編進請求參數;沒有要比對的就什麼都不加。
    package func encode(into encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: WireKey.self)
        try container.encodeIfPresent(session, forKey: .session)
    }
}
