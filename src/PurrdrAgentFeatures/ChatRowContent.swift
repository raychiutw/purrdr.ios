import Foundation
import PurrdrCore
import PurrdrNotificationContent

/// 聊天列(#502,設計稿 A 寬鬆版)的內容:純值,不含版面。列 view(`ChatRowView`)只負責把它畫出來。
///
/// 每列三行(#1255、設計稿 A2):第一行 Tab 名稱(沒有名稱時是「Tab N」),第二行「主機 · 標籤」(標籤是 herdr 或其他來源,#1701;沒有 Workspace 與 Agent 短名),
/// 第三行預覽;右欄是上色的狀態文字(需要你、工作中)或時間,沒有用量環。
public struct ChatRowContent: Equatable, Sendable {
    public enum Line: Equatable, Sendable {
        /// 第一行:Tab 名稱(17pt Semibold);沒有 Tab 的 pane 是它的內容標題。
        case title(String)
        /// 第二行:「主機 · 標籤」(#1701;主機最多 12 字,規則在 `ChatRowLabels`;Agent 名稱只給 VoiceOver)。
        case location(ChatRowLocation)
        /// 開頭是「離開期間」小標籤(有才有),後面是 session 標題(次要色)。
        case detail(awayBadge: String?, sessionTitle: String?)
        /// 第三行:預覽(次要色)。
        case preview(String)
    }

    public enum Avatar: Equatable, Sendable {
        case agent(kind: String)
        case terminal
    }

    public var avatar: Avatar
    /// 頭像裡的字(#1501):Workspace 縮寫,依規則退回 Tab 名稱與 Agent 字母;終端機沒有(畫符號)。
    public var avatarInitials: String?
    /// 頭像右下角的狀態圓點;只有終端機的 Tab 在主機提供 shell 活動(#1011)時才有。
    public var statusDot: AvatarStatusDot?
    public var lines: [Line]
    /// 第一行名稱依搜尋字切段(#1706);沒在搜尋或沒符合時是整段、不標示。
    public var titleSegments: [ChatSearch.Segment] = []
    public var time: AgentRow.Time?
    /// 右欄的狀態文字(Agent 的列才有;終端機沒有)。
    public var statusText: String?
    /// 狀態文字的色調(#1255)。
    public enum StatusTone: Equatable, Sendable { case needsYou, working, neutral }
    public var statusTone: StatusTone = .neutral
    /// 右欄顯示狀態文字(Agent 的列一律顯示,#1255;完成、閒置也標,實心空心圓點只是旁證)。
    public var showsStatusText: Bool { statusText != nil }
    /// 右欄顯示時間:需要你、工作中是「狀態文字取代時間」;完成、閒置是「狀態文字 · 時間」;終端機只有時間。
    public var showsTime: Bool { time != nil && statusTone == .neutral }
    /// 已釘選(#1226):標題後顯示釘選圖示,VoiceOver 念「已釘選」。
    public var isPinned = false
    /// 有使用者還沒看過的新動態(新的需要你或新完成,規則在 `ChatSeenRecord`),或使用者標成未讀(#1721):Tab 名稱粗體,VoiceOver 句首念「New Activity」。
    /// 看過(打開過那個聊天)就是一般字重;字重不是唯一差異(VoiceOver 句子帶文字)。
    public var showsNewActivity = false

    /// 「有新動態」的呈現:有未看過的動態,或使用者自己標成未讀(GLOSSARY「未讀」)。
    public static func showsNewActivity(_ tab: SpacesTab, hasUnseenActivity: Bool) -> Bool {
        hasUnseenActivity || tab.isMarkedUnread
    }

    public init(tab: SpacesTab, hasUnseenActivity: Bool = false, query: String = "") {
        showsNewActivity = Self.showsNewActivity(tab, hasUnseenActivity: hasUnseenActivity)
        isPinned = tab.pinnedAt != nil
        switch tab.avatar {
        case .agent(let kind, let status):
            avatar = .agent(kind: kind)
            let presentation = AgentCatalog.profile(for: AgentID(herdrName: kind)).presentation
            let agentLetter = AgentAvatarStyle.resolveLetter(presentation.avatar.letter, displayName: presentation.displayName)
            // 沒有 Workspace 的對話用標題取縮寫。
            avatarInitials = WorkspaceInitials.make(
                workspace: tab.isStandalone ? nil : tab.location?.workspace, tab: tab.isStandalone ? tab.contentTitle : tab.tabName,
                agentLetter: agentLetter)
            statusDot = status.statusDot
            statusText = String(localized: status.title)
            statusTone = switch status {
            case .blocked: .needsYou
            case .working: .working
            case .done, .idle, .unknown: .neutral
            }
        case .terminal:
            avatar = .terminal
            statusDot = tab.shellActivity.map(Self.dot(for:))
        }
        let first = tab.tabName ?? tab.contentTitle
        let second = first == tab.contentTitle ? nil : tab.contentTitle
        titleSegments = ChatSearch.segments(of: first, query: query)
        var lines: [Line] = [.title(first)]
        if let location = tab.location {
            // 單一列表(#1224、ADR-0032;#1255 起三行):Tab 名稱、主機 · 標籤、預覽。
            // session 標題與「離開期間」標籤不在列上。
            lines.append(.location(ChatRowLocation(hostName: location.hostName, source: location.source)))
            if let agent = tab.agent, let text = Self.previewText(agent.preview) {
                lines.append(.preview(text))
            }
        } else {
            let badge = tab.agent.flatMap { $0.isAway ? Self.awayBadgeText(turns: $0.awayTurns) : nil }
            if badge != nil || second != nil {
                lines.append(.detail(awayBadge: badge, sessionTitle: second))
            }
            if let agent = tab.agent, let text = Self.previewText(agent.preview) {
                lines.append(.preview(text))
            }
        }
        self.lines = lines
        time = tab.agent?.time
    }

    /// 終端機列的圓點(#1011):沿用 Agent 的工作中(主色實心)與閒置(中性空心)。
    package static func dot(for activity: ShellActivity) -> AvatarStatusDot {
        switch activity {
        case .working: AgentStatus.working.statusDot
        case .idle: AgentStatus.idle.statusDot
        }
    }

    /// 預覽文字:需要你時是「Waiting for your input」,使用者自己送出的加「You: 」;沒有訊息時 `nil`(不畫這一行)。
    public static func previewText(_ preview: AgentRow.Preview) -> String? {
        switch preview {
        case .needsInput: String(localized: "Waiting for your input")
        case .message(let text, let fromYou): fromYou ? String(localized: "You: \(text)") : text
        case .none: nil
        }
    }

    /// 「While away」,算出輪數後是「While away · +N turns」(#308)。
    public static func awayBadgeText(turns: Int?) -> String {
        guard let turns, turns > 0 else { return String(localized: "While away") }
        let turnsText = String(localized: "\(turns) turns")
        return String(localized: "While away · +\(turnsText)")
    }

    /// 每行的行數上限:一般字級一行(列高對齊設計稿的 101pt);輔助使用字級不限制(DESIGN.md:支援到 AX5 不截斷)。
    public static func lineLimit(accessibilitySize: Bool) -> Int? {
        accessibilitySize ? nil : 1
    }
}
