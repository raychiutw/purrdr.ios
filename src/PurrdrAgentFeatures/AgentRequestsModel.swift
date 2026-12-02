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
        /// 送出時請求已結束。
        case ended
        case failed
    }

    public private(set) var board = AgentRequestBoard()
    public private(set) var features: [String]?
    public private(set) var isReadOnly = false
    public private(set) var isOnline = true
    /// 訂閱成立、第一份清單已套用。
    public private(set) var isLive = false

    public init(host: any AgentRequestHosting) {}

    public var availability: AgentRequestAvailability { .canAnswer }

    /// 這個 Pane 的卡;主機服務不支援時沒有卡。
    public func card(forPane paneID: String) -> AgentRequestCard? { nil }

    /// 這個 Pane 的畫面讀出的核准提示是否該隱藏(卡片還在等)。
    public func suppressesScreenPrompt(paneID: String) -> Bool { false }

    /// 載入能力與唯讀,訂閱請求並套用推送,直到串流結束。連不上或串流中斷時標成離線後返回。
    public func observe() async {}

    /// 一直觀察;串流中斷或連不上就等一下再試。
    public func run(sleep: @escaping Sleep = Sleeping.task) async {}

    public func answer(_ choice: PermissionChoice, forPane paneID: String) async -> AnswerOutcome { .failed }

    /// 收掉已結束的卡。
    public func dismiss(_ cardID: String) {}
}
