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

    @Test("進入聊天進度指示在轉時(#1123):用量環不轉、顯示空軌道;進度指示消失後用量仍在讀才轉")
    func yieldsToOpenProgress() {
        #expect(UsageRingState.make(summary: nil, isContextLoading: true, isPlanLoading: true, showsOpenProgress: true) == .empty)
        #expect(UsageRingState.make(summary: Self.summary, isContextLoading: true, isPlanLoading: false, showsOpenProgress: true) == .empty)
        #expect(UsageRingState.make(summary: nil, isContextLoading: true, isPlanLoading: true, showsOpenProgress: false) == .loading)
        // 讀完的值不受影響。
        #expect(UsageRingState.make(summary: Self.summary, isContextLoading: false, isPlanLoading: false, showsOpenProgress: true) == .value(Self.summary))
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
