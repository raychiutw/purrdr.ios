import Foundation
import PurrdrCore
@testable import PurrdrFeatures
import Testing

/// 用量環的載入狀態(#644):loading → 有資料／空環;載入用系統 ProgressView,不自畫。
@Suite("用量環載入狀態")
struct UsageRingStateTests {
    static let summary = UsageSummary(source: .context, percent: 40, display: .used, level: .normal)

    @Test("任一來源還沒讀完:載入中(即使已有退回算法的數字);都讀完才顯示百分比")
    func loadingThenValue() {
        #expect(UsageRingState.make(summary: nil, isContextLoading: true, isPlanLoading: true) == .loading)
        #expect(UsageRingState.make(summary: nil, isContextLoading: true, isPlanLoading: false) == .loading)
        #expect(UsageRingState.make(summary: nil, isContextLoading: false, isPlanLoading: true) == .loading)
        #expect(UsageRingState.make(summary: Self.summary, isContextLoading: true, isPlanLoading: true) == .loading)
        #expect(UsageRingState.make(summary: Self.summary, isContextLoading: false, isPlanLoading: false) == .value(Self.summary))
    }

    @Test("都讀完還是沒有資料(沒有用量、未安裝、錯誤):空環")
    func emptyWhenSettled() {
        #expect(UsageRingState.make(summary: nil, isContextLoading: false, isPlanLoading: false) == .empty)
    }

    @Test("進入聊天準備或用量讀取任一為真:同一格就是一個轉圈(.loading),沒有空軌道特例(#1252)")
    func anyLoadingIsSingleSpinner() {
        for open in [true, false] { for context in [true, false] { for plan in [true, false] {
            for summary in [nil, Self.summary] {
                let state = UsageRingState.make(
                    summary: summary, isContextLoading: context, isPlanLoading: plan, showsOpenProgress: open)
                if open || context || plan {
                    #expect(state == .loading, "open=\(open) context=\(context) plan=\(plan)")
                } else {
                    #expect(state == (summary.map(UsageRingState.value) ?? .empty))
                }
            }
        } } }
    }

    @Test("頂列不再額外塞進度項目,也沒有 conversation.openProgress")
    func noExtraToolbarProgressItem() throws {
        let list = try SourceScan.file("AgentListView.swift")
        #expect(!list.contains("if model.showsOpenProgress"))
        #expect(!list.contains("conversation.openProgress"))
    }

    @Test("載入用系統 ProgressView,不自畫動畫")
    func usesSystemProgressView() throws {
        let views = try SourceScan.file("ConversationUsageViews.swift")
        #expect(views.contains("ProgressView()"))
        for banned in [".repeatForever", "*TimelineView*", "*Canvas*", "withAnimation(.linear"] {
            #expect(!views.contains(banned), "用量環載入不要自畫動畫:\(banned)")
        }
    }
}
