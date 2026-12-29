import Foundation
import PurrdrCore

/// 未讀、釘選與需處理數量的規則(#41;行為規格 F2.2、F2.5、F2.6、F2.8)。
///
/// 未讀是推導值，不存旗標：本機只存每個 session 最後開啟的時間(`ChatPreferences.opened`,依主機分開)。
/// 聊天以「主機 + session」識別，所以 herdr 回收 pane 給新 session 時，新 session 沒有開啟紀錄、重新算未讀。
package enum ChatUnread {
    /// 一列在本機的聊天狀態。
    package struct State {
        /// 列上算未讀:有新回覆(`hasNewReply`),或使用者自己標的(`isMarkedUnread`)。
        package var isUnread = false
        /// 依「未讀」規則推導的新回覆(#41)。
        package var hasNewReply = false
        /// 使用者自己標成未讀(#1721):開著的聊天也算(是使用者剛按的)。
        package var isMarkedUnread = false
        /// 離開超過 15 分鐘後才有的未讀(列表列的「離開期間」徽章，#308)。
        package var isAway = false
        /// 離開期間的輪數(已算出才有;只在 `isAway` 時有意義)。
        package var awayTurns: Int?
        package var pinnedAt: Date?
        package var isMuted = false

        package init() {}

        package init(agent: Agent, source: AgentListProjection.Source, visible: Set<ChatRoute>) {
            let isVisible = visible.contains(ChatRoute(host: source.host, paneID: agent.paneID))
            hasNewReply = ChatUnread.isUnread(
                session: agent.sessionID, preview: source.previews[agent.paneID], opened: source.preferences.opened, isVisible: isVisible)
            isMarkedUnread = agent.sessionID.map(source.preferences.markedUnread.contains) ?? false
            isUnread = hasNewReply || isMarkedUnread
            if let session = agent.sessionID {
                isAway = AwaySummary.rowIsAway(isUnread: hasNewReply, openedAt: source.preferences.opened[session], now: source.now)
                awayTurns = isAway ? source.awayTurns[agent.paneID] : nil
                pinnedAt = source.preferences.pinned[session]
                isMuted = source.preferences.muted.contains(session)
            }
        }

        /// 右欄的狀態記號：未讀的回覆是 `done`(實心圓)、已讀是 `idle`(空心圓),不論 herdr 最後回報 done 或 idle。
        /// 需要你、工作中照 herdr;`unknown` 已讀時維持灰色。
        package func displayStatus(_ status: AgentStatus) -> AgentStatus {
            switch status {
            case .blocked, .working: status
            case .done, .idle, .unknown: isUnread ? .done : (status == .unknown ? .unknown : .idle)
            }
        }
    }

    /// - 不算未讀：目前開著的聊天;沒有 session(開啟紀錄無處可記，點永遠清不掉);沒有預覽;預覽是自己送出的;預覽沒有時間。
    /// - 算未讀：這個 session 從未開啟過，或預覽時間晚於最後開啟時間。
    package static func isUnread(session: String?, preview: MessagePreview?, opened: [String: Date], isVisible: Bool) -> Bool {
        guard !isVisible, let session, let preview, !preview.isFromUser, let date = preview.date else { return false }
        guard let openedAt = opened[session] else { return true }
        return date > openedAt
    }

    /// 需要處理的 workspace 數：有 blocked 或未讀 Agent 的 workspace 各算一次。
    /// 目前開著的聊天不算：開著的 Agent 所在的 workspace 只算兄弟的 blocked(行為規格 F2.8)。
    package static func attentionCount(sources: [AgentListProjection.Source], visible: Set<ChatRoute>) -> Int {
        sources.reduce(0) { count, source in
            guard let snapshot = source.snapshot else { return count }
            let byWorkspace = Dictionary(grouping: snapshot.agents, by: \.placement)
            return count + byWorkspace.values.filter { agents in
                let visibleHere = agents.contains { visible.contains(ChatRoute(host: source.host, paneID: $0.paneID)) }
                return agents.contains { agent in
                    if visible.contains(ChatRoute(host: source.host, paneID: agent.paneID)) { return false }
                    if agent.effectiveStatus == .blocked { return true }
                    return !visibleHere && State(agent: agent, source: source, visible: visible).isUnread
                }
            }.count
        }
    }
}
