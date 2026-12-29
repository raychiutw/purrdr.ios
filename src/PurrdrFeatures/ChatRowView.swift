import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 共用聊天列(#502;#1255 起依設計稿 A2「三行」;Tab 名稱只有未看過的新動態才粗體):Spaces 的 Tab 列與載入骨架(#496)都用它。
///
/// 左邊是 36pt 圓形頭像(右下角四色狀態圓點),中間三行:Tab 名稱(16pt Semibold)靠左加狀態文字(需要你、工作中上色)
/// 或時間靠右;「主機 · 標籤」(#1701:標籤是 herdr 或其他來源);預覽一行。
/// 沒有用量環與 Agent 短名(VoiceOver 句子仍念 Agent 名稱)。輔助使用字級時右欄堆到標題下方。內容在 `ChatRowContent`,這裡只有版面。
struct ChatRowView: View {
    let content: ChatRowContent
    /// 「需要你」段落裡最新轉變那一列尾端的「剛剛」(#531);其他列 `nil`。
    var justNowText: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 設計稿 A2 標註:上下內距 10、左右 16。
    static let rowInsets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)

    private var isStacked: Bool { dynamicTypeSize.isAccessibilitySize }
    private var lineLimit: Int? { ChatRowContent.lineLimit(accessibilitySize: isStacked) }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AgentStatusAvatar(content: avatarContent, dot: content.statusDot)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(content.lines.enumerated()), id: \.offset) { index, line in
                    if index == 0 { titleRow(line) } else { lineView(line) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var avatarContent: AgentStatusAvatar.Content {
        switch content.avatar {
        case .agent(let kind): .agent(AgentID(herdrName: kind), initials: content.avatarInitials)
        case .terminal: .terminal
        }
    }

    /// 第一行:Tab 名稱靠左,右欄(狀態文字或時間)靠右;輔助使用字級右欄堆到下方。
    @ViewBuilder
    private func titleRow(_ line: ChatRowContent.Line) -> some View {
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            lineView(line)
            if !isStacked { Spacer(minLength: 0) }
            trailingColumn
        }
    }

    @ViewBuilder
    private func lineView(_ line: ChatRowContent.Line) -> some View {
        switch line {
        case .title(let text):
            // 按鈕列的 label 會被 tint 染成主色,所以指定固定色。
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(highlightedTitle(text))
                    .font(.callout.weight(content.showsNewActivity ? .semibold : .regular))
                    .foregroundStyle(.palette(.ink))
                    .lineLimit(lineLimit)
                    .fixedSize(horizontal: false, vertical: isStacked)
                if content.isPinned {
                    // 釘選圖示(#1226):只是視覺標示,VoiceOver 由列的句子念「Pinned」。
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(.palette(.inkSecondary))
                        .accessibilityHidden(true)
                        .accessibilityIdentifier("chatRow.pinned")
                }
            }
        case .location(let location):
            locationView(location)
        case .detail(let badge, let sessionTitle):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let badge {
                    Text(verbatim: badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.palette(.ink))
                        .padding(.horizontal, 6)
                        .surfaceMark(.tag, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                if let sessionTitle {
                    Text(verbatim: sessionTitle)
                        .font(.purrdr(.chatRowTitle))
                        .foregroundStyle(.palette(.inkSecondary))
                        .lineLimit(lineLimit)
                        .fixedSize(horizontal: false, vertical: isStacked)
                        .accessibilityIdentifier("chatRow.sessionTitle")
                }
            }
        case .preview(let text):
            Text(verbatim: text)
                .font(.purrdr(.chatRowPreview))
                .foregroundStyle(.palette(.inkSecondary))
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: isStacked)
                .accessibilityIdentifier("chatRow.preview")
        }
    }

    /// 名稱裡符合搜尋字的部分加底色(#1706,色票 `search-highlight`);字色不變。
    private func highlightedTitle(_ text: String) -> AttributedString {
        guard content.titleSegments.contains(where: \.isMatch) else { return AttributedString(text) }
        return content.titleSegments.reduce(into: AttributedString()) { title, segment in
            var run = AttributedString(segment.text)
            if segment.isMatch { run.backgroundColor = PaletteColor.searchHighlight.color }
            title += run
        }
    }

    private func locationView(_ location: ChatRowLocation) -> some View {
        ChatRowLocationView(location: location, isStacked: isStacked)
    }

    /// 右欄:「剛剛」標記;需要你、工作中是上色的狀態文字(取代時間);完成、閒置是次要色的「狀態文字 · 時間」。
    /// 窄寬時時間先被截、狀態文字不截;輔助使用字級下整欄在 Tab 名稱下方,狀態文字後面接時間。
    @ViewBuilder
    private var trailingColumn: some View {
        if content.showsTime || justNowText != nil || content.showsStatusText {
            HStack(spacing: 4) {
                if let justNowText {
                    Text(verbatim: justNowText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.palette(.ink))
                        .padding(.horizontal, 8)
                        .background(.palette(.needsYouWash), in: Capsule())
                        .accessibilityIdentifier("chatRow.justNow")
                }
                if content.showsStatusText, let statusText = content.statusText {
                    Text(verbatim: statusText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(statusStyle)
                        .lineLimit(lineLimit)
                        .fixedSize(horizontal: !isStacked, vertical: false)
                        .layoutPriority(1)
                        .accessibilityIdentifier("chatRow.status")
                }
                if content.showsTime, let time = content.time {
                    let timeText = content.showsStatusText ? "· \(time.text())" : time.text()
                    Text(verbatim: timeText)
                        .font(.footnote)
                        .foregroundStyle(.palette(.inkSecondary))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityIdentifier("chatRow.time")
                }
            }
        }
    }

    private var statusStyle: Color { Self.statusToken(for: content.statusTone).color }

    /// 右欄狀態文字的色票。
    nonisolated static func statusToken(for tone: ChatRowContent.StatusTone) -> PaletteColor {
        switch tone {
        case .needsYou: .statusNeedsYou
        case .working: .statusWorking
        case .neutral: .inkSecondary
        }
    }

    /// VoiceOver 句子:(有新動態時先念「New Activity」)Tab 名稱、session 標題、主機、Workspace 與標籤、Agent 名稱、狀態、離開期間、預覽、時間(列上沒有用量環,#1255)。狀態圓點不另成元素,由這句念出。
    static func accessibilityText(_ tab: SpacesTab, justNow: Bool = false, hasUnseenActivity: Bool = false) -> String {
        let first = tab.tabName ?? tab.contentTitle
        // 有新動態時句首先念「New Activity」,使用者在列表上先知道哪一列有新動態(粗體不是唯一差異)。
        var parts: [String?] = [
            ChatRowContent.showsNewActivity(tab, hasUnseenActivity: hasUnseenActivity) ? String(localized: "New Activity") : nil, first, first == tab.contentTitle ? nil : tab.contentTitle,
        ]
        if tab.pinnedAt != nil { parts.append(String(localized: "Pinned")) }
        // 單一列表(#1224):一列一句,念完整主機名(縮寫只給畫面)、Workspace 與標籤;沒有段落標題,所以沒有 VoiceOver 標題轉子。
        if let location = tab.location {
            // Workspace 不在畫面上,但仍念出來:看得到的人能從頭像縮寫分辨。
            let place = [location.hostName, location.workspace, location.source].compactMap { $0 }.joined(separator: ", ")
            parts.append(String(localized: "On \(place)"))
        }
        switch tab.avatar {
        case .agent(let kind, let status):
            parts += [AgentID(herdrName: kind).displayName, String(localized: status.title)]
        case .terminal:
            parts += [String(localized: "Terminal")]
            switch tab.shellActivity {
            case .working: parts.append(String(localized: AgentStatus.working.title))
            case .idle: parts.append(String(localized: AgentStatus.idle.title))
            case nil: break
            }
        }
        if let agent = tab.agent {
            parts += [
                agent.isAway ? String(localized: "New since you were away") : nil,
                ChatRowContent.previewText(agent.preview), agent.time?.text(),
            ]
        }
        if justNow { parts.append(JustNowLabel.text) }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}

extension ChatRowContent {
    /// 骨架畫面(#496)的佔位列內容:假資料撐出同樣的三行與右欄,`.skeleton` 畫成灰塊。
    static func placeholder(_ index: Int) -> ChatRowContent {
        var tab = SpacesTab(
            host: .demo, key: "placeholder-\(index)", title: "Agent name placeholder",
            target: .pane(ChatRoute(host: .demo, paneID: "placeholder-\(index)")), avatar: .agent(kind: AgentID.claude.canonicalName, status: .idle),
            tabName: "Tab name",
            agent: AgentRow(
                paneID: "placeholder-\(index)", title: "Agent name placeholder", subtitle: "",
                preview: .message("The latest message from this agent", fromYou: false), time: .now, status: .idle))
        tab.location = SpacesTab.Location(hostName: "Host name", workspaceID: "placeholder", workspace: "Workspace", source: "Source")
        return ChatRowContent(tab: tab)
    }
}

/// 聊天列第二行「主機 · 標籤」(#1701):主機不折行且完整保留;標籤是外框小字。
/// 一行放得下就一行;輔助使用字級放不下時改成主機一行、標籤在下面。
struct ChatRowLocationView: View {
    /// 量測的部位(測試用,`probe` 回報各部位的實際寬度)。
    enum Part { case host, source }

    let location: ChatRowLocation
    let isStacked: Bool
    /// 測試接點:有值時回報主機與標籤的實際寬度(正式程式不設,不量測)。
    var probe: (@MainActor (Part, CGFloat) -> Void)?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            locationLine
            if isStacked {
                VStack(alignment: .leading, spacing: 4) {
                    hostText(truncatable: true)
                    if let source = location.source { sourceTag(source) }
                }
            }
        }
        .accessibilityIdentifier("chatRow.location")
    }

    /// 主機文字:一行不折行;一般版面 `fixedSize` 保住完整寬度,只有堆疊版面(列寬可能放不下)才允許尾端省略。
    @ViewBuilder
    private func hostText(truncatable: Bool) -> some View {
        if truncatable {
            Text(verbatim: location.host)
                .font(.footnote)
                .foregroundStyle(.palette(.ink))
                .lineLimit(ChatRowLocation.hostWrapsLines ? nil : 1)
                .truncationMode(.tail)
                .measured(.host, probe)
        } else {
            Text(verbatim: location.host)
                .font(.footnote)
                .foregroundStyle(.palette(.ink))
                .lineLimit(ChatRowLocation.hostWrapsLines ? nil : 1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(ChatRowLocation.hostLayoutPriority)
                .measured(.host, probe)
        }
    }

    private func sourceTag(_ source: String) -> some View {
        Text(verbatim: source)
            .font(.caption)
            .foregroundStyle(.palette(.ink))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 5)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.palette(.inkSecondary)))
            .measured(.source, probe)
    }

    private var locationLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            hostText(truncatable: false)
            if let source = location.source {
                Text(verbatim: " · ")
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                sourceTag(source)
                    .layoutPriority(ChatRowLocation.sourceLayoutPriority)
            }
        }
    }
}

private extension View {
    /// 有 `probe` 才量寬度回報(正式程式沒有)。
    @ViewBuilder
    func measured(_ part: ChatRowLocationView.Part, _ probe: (@MainActor (ChatRowLocationView.Part, CGFloat) -> Void)?) -> some View {
        if let probe {
            onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { probe(part, $0) }
        } else {
            self
        }
    }
}
