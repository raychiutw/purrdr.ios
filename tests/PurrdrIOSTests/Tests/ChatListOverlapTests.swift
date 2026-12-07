#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 診斷 bug「訊息之後載入的資料會直接疊在原來的畫面上,重新捲動後恢復正常」(分支 diag/chat-list-overlap)。
///
/// 症狀的結構:後來才套用的內容(快取之後主機補齊、往上補讀、Agent 工作中追加)讓某些列的 frame 沒跟上實際內容高度,
/// 於是相鄰列的內容畫在同一塊位置。這裡斷言「落定之後、**不重新捲動**」:
///   1. 所有列(含畫面外)的 layout frame 兩兩不重疊,且最後一列底緣與 contentSize 一致;
///   2. 畫面上每個 cell 的 frame 與 layout attributes 一致;
///   3. 每個 cell 的 frame 高度不小於內容的理想高度(小於就是文字溢出到下一列,也就是使用者看到的疊字)。
/// 第 3 項是最貼近截圖的訊號。
@Suite(.serialized)
@MainActor
struct ChatListOverlapTests {
    let helper = ChatSelfSizingTests()
    static let xxxl = UIContentSizeCategory.extraExtraExtraLarge

    /// 回傳所有違規的描述;空陣列代表版面正確。
    static func layoutProblems(_ rig: ChatSelfSizingTests.Rig) -> [String] {
        layoutProblems(window: rig.mounted.window, scroll: rig.scroll)
    }

    static func layoutProblems(window: UIWindow, scroll: UICollectionView) -> [String] {
        window.layoutIfNeeded()
        let layout = scroll.collectionViewLayout
        var problems: [String] = []
        let count = scroll.numberOfItems(inSection: 0)
        var frames: [(item: Int, frame: CGRect)] = []
        for item in 0..<count {
            if let attributes = layout.layoutAttributesForItem(at: IndexPath(item: item, section: 0)) {
                frames.append((item, attributes.frame))
            }
        }
        for pair in zip(frames, frames.dropFirst()) where pair.1.frame.minY < pair.0.frame.maxY - 0.5 {
            problems.append("layout 列 \(pair.0.item) 與 \(pair.1.item) 重疊 \(Int(pair.0.frame.maxY - pair.1.frame.minY))pt")
        }
        if let last = frames.last {
            let bottomEdge = last.frame.maxY + 12
            let content = scroll.contentSize.height
            if content > scroll.bounds.height, abs(content - bottomEdge) > 1 {
                problems.append("contentSize \(Int(content)) 與最後一列底緣 \(Int(bottomEdge)) 不一致")
            }
        }
        for indexPath in scroll.indexPathsForVisibleItems.sorted() {
            guard let cell = scroll.cellForItem(at: indexPath), let attributes = layout.layoutAttributesForItem(at: indexPath) else { continue }
            if abs(cell.frame.minY - attributes.frame.minY) > 1 || abs(cell.frame.height - attributes.frame.height) > 1 {
                problems.append("cell \(indexPath.item) frame \(cell.frame.integral) 與 layout \(attributes.frame.integral) 不一致")
            }
            let fitted = cell.contentView.systemLayoutSizeFitting(
                CGSize(width: cell.bounds.width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            if cell.frame.height < fitted - 1 {
                problems.append("cell \(indexPath.item) 框高 \(Int(cell.frame.height)) 小於內容 \(Int(fitted))(溢出 \(Int(fitted - cell.frame.height))pt,疊到下一列)")
            }
        }
        for indexPath in scroll.indexPathsForVisibleItems.sorted() {
            guard let cell = scroll.cellForItem(at: indexPath) else { continue }
            for textView in textViews(in: cell.contentView) {
                let inCell = textView.convert(textView.bounds, to: cell)
                if inCell.maxY > cell.bounds.height + 1 {
                    problems.append("cell \(indexPath.item) 內文字元件底緣 \(Int(inCell.maxY)) 超出 cell 高度 \(Int(cell.bounds.height))")
                }
                if let segment = textView as? MarkdownSegmentTextView, textView.bounds.width > 0 {
                    let needed = segment.readingSize(forWidth: textView.bounds.width).height
                    if textView.bounds.height < needed - 1 {
                        problems.append("cell \(indexPath.item) 文字元件高 \(Int(textView.bounds.height)) 小於文字需要的 \(Int(needed))(文字被截或溢出)")
                    }
                }
            }
        }
        return problems
    }

    static func textViews(in view: UIView) -> [UITextView] {
        var found: [UITextView] = []
        if let textView = view as? UITextView { found.append(textView) }
        for child in view.subviews { found += textViews(in: child) }
        return found
    }

    /// 落定後檢查一次,再多等 1 秒檢查第二次(排除「還在補量」的暫態;使用者看到的是不重新捲動就一直疊著)。
    func expectNoOverlap(_ rig: ChatSelfSizingTests.Rig, _ name: String) async throws {
        try await helper.settle(rig)
        let first = Self.layoutProblems(rig)
        try await Task.sleep(for: .seconds(1))
        let second = Self.layoutProblems(rig)
        print("OVERLAP \(name) first=\(first.count) second=\(second.count) offset=\(Int(rig.scroll.contentOffset.y)) content=\(Int(rig.scroll.contentSize.height)) following=\(rig.controller.isFollowingLatest)")
        for problem in second.prefix(12) { print("OVERLAP   \(name): \(problem)") }
        #expect(second.isEmpty, "\(name):落定後仍有 \(second.count) 項版面違規,例如 \(second.first ?? "")")
    }

    func push(_ line: String, _ mounted: inout ConversationLayoutTests.Mounted) async {
        await ChatSelfSizingTests.layoutTests.push(line, to: &mounted)
    }

    // MARK: - (c) Agent 工作中持續追加(跟隨最新)

    @Test("(c) 跟隨最新時連續追加 Agent 回覆(XXXL):落定後列不重疊")
    func followingAppendsDoNotOverlap() async throws {
        let rig = try await helper.rig(lines: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(100), paged: true, category: Self.xxxl)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await helper.settle(rig)
        var mounted = rig.mounted
        for line in ChatSelfSizingTests.heavyLines(20, firstIndex: 500) {
            await push(line, &mounted)
            try await Task.sleep(for: .milliseconds(120))
        }
        try await expectNoOverlap(rig, "followingAppends")
    }

    @Test("(c) 跟隨最新時一次湊進 20 則(XXXL):落定後列不重疊")
    func followingBurstDoesNotOverlap() async throws {
        let rig = try await helper.rig(lines: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(100), paged: true, category: Self.xxxl)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await helper.settle(rig)
        var mounted = rig.mounted
        for line in ChatSelfSizingTests.heavyLines(20, firstIndex: 500) { await push(line, &mounted) }
        try await expectNoOverlap(rig, "followingBurst")
    }

    @Test("(c) 閱讀中(沒跟隨)連續追加(XXXL):落定後列不重疊")
    func readingAppendsDoNotOverlap() async throws {
        let rig = try await helper.rig(lines: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(100), paged: true, category: Self.xxxl)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await helper.settle(rig)
        try await helper.scrollAsReader(rig, toY: rig.scroll.contentOffset.y - 1300)
        var mounted = rig.mounted
        for line in ChatSelfSizingTests.heavyLines(20, firstIndex: 500) {
            await push(line, &mounted)
            try await Task.sleep(for: .milliseconds(120))
        }
        try await expectNoOverlap(rig, "readingAppends")
    }

    // MARK: - (b) 往上補讀舊訊息

    @Test("(b) 往上補讀舊頁併入(XXXL,停在頂端):落定後列不重疊")
    func loadOlderAtTopDoesNotOverlap() async throws {
        let rig = try await helper.rig(lines: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(400), paged: true, category: Self.xxxl)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await helper.settle(rig)
        try await helper.scrollAsReader(rig, toY: -rig.scroll.adjustedContentInset.top)
        await rig.mounted.model.loadOlder()
        try await expectNoOverlap(rig, "loadOlderTop")
    }

    @Test("(b) 往上補讀舊頁併入(XXXL,離頂端兩個畫面):落定後列不重疊")
    func loadOlderNearTopDoesNotOverlap() async throws {
        let rig = try await helper.rig(lines: ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(400), paged: true, category: Self.xxxl)
        defer { rig.mounted.chat.cancel(); rig.mounted.window.isHidden = true }
        try await helper.settle(rig)
        let top = -rig.scroll.adjustedContentInset.top
        try await helper.scrollAsReader(rig, toY: top + 2 * rig.scroll.bounds.height)
        await rig.mounted.model.loadOlder()
        try await expectNoOverlap(rig, "loadOlderNearTop")
    }

    // MARK: - (a) 先顯示快取、主機之後補齊

    @Test("(a) 有快取、主機逾時後才回(XXXL):主機內容併入後列不重疊")
    func cacheThenHostDoesNotOverlap() async throws {
        let opened = try await helper.openWithCache(category: Self.xxxl, hostDelaysPastTimeout: true)
        defer { opened.rig.mounted.chat.cancel(); opened.rig.mounted.window.isHidden = true }
        try await expectNoOverlap(opened.rig, "cacheThenHost")
    }

    @Test("(a) 有快取、主機正常回(預設字級):列不重疊")
    func cacheThenHostDefaultSizeDoesNotOverlap() async throws {
        let opened = try await helper.openWithCache(category: .large, hostDelaysPastTimeout: false)
        defer { opened.rig.mounted.chat.cancel(); opened.rig.mounted.window.isHidden = true }
        try await expectNoOverlap(opened.rig, "cacheThenHostDefault")
    }
}
#endif
