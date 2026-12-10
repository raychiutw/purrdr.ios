#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// #1281:開啟長對話(XXXL)、使用者沒有任何手勢時,快取先顯示、主機內容後接上、列高重新量準之後,最終一定停在最底。
/// 不靠真實時間:等「列表穩定」(contentSize 與位移連續幾輪不變)才量,逾時只是保護。
@Suite(.serialized)
@MainActor
struct ChatOpeningPositionTests {
    static let layoutTests = ConversationLayoutTests()
    static let category = UIContentSizeCategory.extraExtraExtraLarge

    /// 快取只有中段(頭尾都缺):主機內容接上時,上方與下方同時多出列,列高全部要重新量。
    func openWithMiddleCache(cacheRange: Range<Int>, total: Int, category: UIContentSizeCategory) async throws -> (scroll: UICollectionView, afterCache: Int, mounted: ConversationLayoutTests.Mounted) {
        let all = ConversationLayoutTests.lines + ChatSelfSizingTests.heavyLines(total)
        let cachedLines = Array(all[cacheRange])
        let cache = InMemoryConversationCache()
        let windowStart = ConversationLayoutTests.bytes(all[..<cacheRange.lowerBound])
        await cache.save(
            CachedConversation(
                sessionID: ConversationLayoutTests.sessionID, messages: cachedLines.flatMap(HostSideClaudeTranscript.messages(in:)),
                metadata: TranscriptMetadata(), path: ConversationLayoutTests.path,
                cursor: windowStart + ConversationLayoutTests.bytes(cachedLines), windowStart: windowStart),
            chatKey: ConversationLayoutTests.paneID)
        let mounted = try await Self.layoutTests.open(
            window: all, contentSizeCategory: category, sceneActive: true, paged: true, cache: cache, holdsTranscripts: true)
        var scroll: UICollectionView?
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
            if scroll == nil { scroll = ConversationLayoutTests.findCollectionView(mounted.window) }
            if let list = scroll, list.numberOfItems(inSection: 0) > 0 { break }
        }
        let list = try #require(scroll, "列表一直沒有內容")
        try await settle(list, mounted.window)
        let afterCache = ChatSelfSizingTests.distanceFromBottom(list)
        await mounted.connection.releaseTranscripts()
        try await chatListPause(.milliseconds(300))
        try await settle(list, mounted.window)
        return (list, afterCache, mounted)
    }

    func settle(_ scroll: UICollectionView, _ window: UIWindow, maxSeconds: Double = 8) async throws {
        var stable = 0
        var last = (scroll.contentSize.height, scroll.contentOffset.y)
        let deadline = ContinuousClock.now + .seconds(maxSeconds)
        while stable < 12, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            window.layoutIfNeeded()
            let now = (scroll.contentSize.height, scroll.contentOffset.y)
            stable = now == last ? stable + 1 : 0
            last = now
        }
    }

    @Test("開啟(XXXL):快取只有中段、主機內容後接上,沒有手勢,最終停在最底")
    func middleCacheThenHostEndsAtBottom() async throws {
        let r = try await openWithMiddleCache(cacheRange: 40..<90, total: 100, category: Self.category)
        defer { r.mounted.chat.cancel(); r.mounted.window.isHidden = true }
        let controller = try #require(DiagnosticRecorderIOSTests.controller(of: r.scroll))
        let final = ChatSelfSizingTests.distanceFromBottom(r.scroll)
        print("SIZING middleCache afterCache=\(r.afterCache) final=\(final) following=\(controller.isFollowingLatest) rows=\(r.scroll.numberOfItems(inSection: 0))")
        #expect(abs(r.afterCache) <= 1, "快取畫面離最底 \(r.afterCache)pt")
        #expect(final <= 1, "主機內容接上後離最底 \(final)pt")
    }

    @Test("開啟(XXXL):快取是較舊的尾端、主機內容後接上,沒有手勢,最終停在最底")
    func staleTailCacheThenHostEndsAtBottom() async throws {
        let r = try await openWithMiddleCache(cacheRange: 60..<94, total: 100, category: Self.category)
        defer { r.mounted.chat.cancel(); r.mounted.window.isHidden = true }
        let controller = try #require(DiagnosticRecorderIOSTests.controller(of: r.scroll))
        let final = ChatSelfSizingTests.distanceFromBottom(r.scroll)
        print("SIZING staleTail afterCache=\(r.afterCache) final=\(final) following=\(controller.isFollowingLatest) rows=\(r.scroll.numberOfItems(inSection: 0))")
        #expect(final <= 1, "主機內容接上後離最底 \(final)pt")
    }

    @Test("開啟(XXXL):各種快取與主機視窗的組合,沒有手勢,最終都停在最底")
    func cacheAndHostWindowMatrix() async throws {
        let cases: [(name: String, range: Range<Int>, total: Int)] = [
            ("headCache", 0..<94, 100),
            ("olderThanHostWindow", 10..<60, 400),
            ("tinyTail", 380..<394, 400),
            ("longStaleTail", 300..<394, 400),
        ]
        var failures: [String] = []
        for item in cases {
            let r = try await openWithMiddleCache(cacheRange: item.range, total: item.total, category: Self.category)
            let final = ChatSelfSizingTests.distanceFromBottom(r.scroll)
            let controller = DiagnosticRecorderIOSTests.controller(of: r.scroll)
            print("SIZING matrix \(item.name) afterCache=\(r.afterCache) final=\(final) following=\(controller?.isFollowingLatest ?? false) rows=\(r.scroll.numberOfItems(inSection: 0))")
            if final > 1 { failures.append("\(item.name):\(final)") }
            r.mounted.chat.cancel()
            r.mounted.window.isHidden = true
        }
        #expect(failures.isEmpty, "最終沒停在最底:\(failures)")
    }
}
#endif
