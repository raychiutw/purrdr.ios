import PurrdrAgentFeatures
import PurrdrCore
import PurrdrDesign
import SwiftUI

/// 對話列表內容的計算(#584):只讀列表自己需要的狀態(列、待送項目、離開摘要、工作中指示…),
/// 不讀頂列標題、橫幅、進度這類狀態摘要。畫面的 body 因此不會在那些狀態變化時重建整份列表內容。
@MainActor
enum ConversationListContentBuilder {
    /// 沒有任何可顯示的內容:列表照常存在(常駐),說明文字畫在列表上面(#487)。
    /// 認不出 session(#400)時,工作中指示不蓋掉說明:沒有對話可顯示,使用者需要知道原因與解法。
    static func isEmptyState(_ model: ConversationModel) -> Bool {
        model.isHoldingForOpen || model.phase == .missingSession || model.phase == .needsIntegration
            || model.entries.isEmpty && model.pendingItems.isEmpty && model.approvalCard == nil && !model.needsHostServiceUpdateToAnswer
            && model.answerAtSourceName == nil && !model.isReadingSourceRequest
            && !model.showsWorkingIndicator
    }

    /// 整頁說明要不要接手觸控:只有帶按鈕或可拷貝指令的才要;其餘讓手指按在說明上也拉得到底下的訊息列表。
    static func placeholderTakesTouches(_ model: ConversationModel) -> Bool {
        model.showsOpenFailure || model.phase == .missingSession || model.phase == .needsIntegration
    }

    private static func rendersPendingRow(_ item: PendingItem, model: ConversationModel) -> Bool {
        switch item.kind {
        case .offlineQueued, .offlineProblem: model.queuedPrompts.contains { "queued-\($0.id.uuidString)" == item.id }
        case .sendWhenDone(let position): position == 1 && model.visibleSendWhenDoneQueue != nil
        }
    }

    /// 每輪開頭的頭像與名稱(#351)。
    private static func agentTurnHeader(_ model: ConversationModel) -> AgentTurnHeader {
        AgentTurnHeader(kind: AgentID(herdrName: model.agentKind ?? ""), name: model.agentName)
    }

    /// 列表由上而下的列與各列內容。列 id 取自對話時間軸(`model.rows`):回音被確認後 id 不變。
    static func make(_ model: ConversationModel) -> ChatListContent {
        // 進入聊天的準備還沒完成(#942):列表不收到內容;準備好才一次給全部,直接落在最新底部。
        if model.isHoldingForOpen { return ChatListContent(ids: [], rows: [:]) }
        let isEmptyState = Self.isEmptyState(model)
        var rows = model.rows
        var awayAnchorRowID: String?
        if let summary = model.awaySummary {
            if model.isAwayCollapsed {
                let hiddenEntryIDs = summary.hiddenIDs(in: rows.map { $0.entry.id })
                rows = rows.filter { !hiddenEntryIDs.contains($0.entry.id) }
            }
            awayAnchorRowID = rows.first { $0.entry.id == summary.anchorID }?.id
        }
        let turnStartIDs = ConversationEntry.turnStartTextIDs(in: rows.map(\.entry))
        let turnHeader = agentTurnHeader(model)
        let pendingItems = model.pendingItems.filter { rendersPendingRow($0, model: model) }
        let noticeText = model.visibleSendWhenDoneQueue?.notice
        let sourceHint = model.answerAtSourceName != nil || model.isReadingSourceRequest
        let showsPrompt = model.approvalCard != nil || model.needsHostServiceUpdateToAnswer || sourceHint
        let showsWorking = model.showsWorkingIndicator && model.workingSince != nil
        let showsOlder = !isEmptyState

        var rowContents: [String: ChatListRowContent] = [:]
        if showsOlder { rowContents[ChatListRowPlan.olderID] = .older(model.older) }
        for row in rows {
            rowContents[row.id] = .entry(row, turnHeader: turnStartIDs.contains(row.entry.id) ? turnHeader : nil)
        }
        if awayAnchorRowID != nil, let summary = model.awaySummary {
            rowContents[ChatListRowPlan.awayID] = .away(summary, isCollapsed: model.isAwayCollapsed)
        }
        for item in pendingItems { rowContents[item.id] = .pending(item) }
        if let noticeText { rowContents[ChatListRowPlan.noticeID] = .notice(noticeText) }
        if showsPrompt { rowContents[ChatListRowPlan.promptID] = .prompt(
            cardID: model.approvalCard?.id, isAwaiting: model.approvalCard?.isAwaiting == true,
            needsUpdate: model.needsHostServiceUpdateToAnswer, sourceHint: model.answerAtSourceName ?? (model.isReadingSourceRequest ? "" : nil)) }
        if showsWorking { rowContents[ChatListRowPlan.workingID] = .working }

        let ids = ChatListRowPlan.ids(
            includesOlder: showsOlder, rowIDs: rows.map(\.id), awayAnchorID: awayAnchorRowID, pendingIDs: pendingItems.map(\.id),
            noticeID: noticeText == nil ? nil : ChatListRowPlan.noticeID, showsPrompt: showsPrompt, showsWorking: showsWorking)
        return ChatListContent(ids: ids, rows: rowContents)
    }
}

/// 聊天畫面頂端沒有標題(#739,取代 #714 的標題膠囊與 #618 的副標題):不顯示 Tab 名稱與狀態,頂端只剩返回鈕與右上膠囊。
/// 仍設 `navigationTitle`(Tab 名稱),VoiceOver 進入畫面、iPad 視窗標題與下一頁的返回鈕讀得到;離線與重新連線由對話上方的橫幅說明。
struct ConversationNavigationTitle: ViewModifier {
    let model: ConversationModel
    @Environment(\.paneWindowTitle) private var paneWindowTitle

    private var title: String { paneWindowTitle ?? ConversationTitle.display(model) }

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .hidesNavigationTitle()
    }
}

@MainActor
enum ConversationTitle {
    /// Tab 名稱;還沒讀到 snapshot 退回 Workspace 名稱,再沒有就是「Chat」。
    static func display(_ model: ConversationModel) -> String {
        let header = model.statusSummary.header
        return header.capsuleName.isEmpty ? String(localized: "Chat") : header.capsuleName
    }
}

/// VoiceOver 公告:讀 items 與狀態的變化,自己持有節流狀態,不放在對話畫面的 body 裡。
struct ConversationAnnouncement: ViewModifier {
    let model: ConversationModel
    @State private var announcer = ConversationAnnouncer()

    func body(content: Content) -> some View {
        content
            .onChange(of: ConversationAnnouncer.Input(items: model.items, status: model.agentStatus, title: ConversationTitle.display(model)), initial: true) { _, input in
                announce(announcer.observe(input, now: .now))
            }
            // 節流期間留著的公告：時間到再念。
            .task(id: announcer.pendingDeadline) {
                guard let deadline = announcer.pendingDeadline else { return }
                try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                announce(announcer.flush(now: .now))
            }
    }

    private func announce(_ text: String?) {
        guard let text else { return }
        AccessibilityNotification.Announcement(text).post()
    }
}

/// 頂列下方唯一的一條浮動橫幅(#348):對話紀錄問題、唯讀與主機服務版本都在這裡,輸入列與卡片不再重複。
struct ConversationBannerView: View {
    let model: ConversationModel

    var body: some View {
        if let kind = model.statusSummary.banner {
            VStack(spacing: 2) {
                Label {
                    kind.text
                } icon: {
                    Image(systemName: kind.symbol)
                }
                    .font(.footnote)
                    .foregroundStyle(.palette(.inkSecondary))
                if model.isOffline, let updatedAt = model.offlineUpdatedAt {
                    Text("Last updated \(updatedAt, format: .dateTime.month().day().hour().minute())")
                        .font(.caption)
                        .foregroundStyle(.palette(.inkSecondary))
                        .accessibilityIdentifier("conversation.lastUpdated")
                }
            }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .floatingGlass(in: RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal)
                .padding(.bottom, 8)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("conversation.banner")
        }
    }
}
