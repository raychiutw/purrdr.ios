#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport

/// 第二輪診斷(分支 diag/chat-list-overlap):不經假主機,直接驅動 `ChatListViewController.update(content:)`,
/// 讓**同一 id 的列就地變高**——Agent 串流(同一則 Agent 訊息的 Markdown 持續變長,含多段落、程式碼、表格)、
/// 較早的列內容被換長,以及 (d) 列內容沒變、但 hosted view 之後自己變高(圖片載入、展開區塊)。
/// 斷言與第一輪相同(不重新捲動):layout 不重疊、cell 框高 >= 理想高度、cell 內文字元件沒超出 cell。輸出前綴 `OVERLAP`。
@Suite(.serialized)
@MainActor
struct ChatListInPlaceGrowthTests {
    static let xxxl = UIContentSizeCategory.extraExtraExtraLarge

    /// (d) 用:列內容(`ChatListRowContent`)不變,hosted view 觀察它,變了就改高度(像 AsyncImage 載入完、可展開區塊展開)。
    @MainActor
    final class GrowGate: ObservableObject {
        @Published var isGrown = false
    }

    struct GrowingBlock: View {
        @ObservedObject var gate: GrowGate
        var body: some View {
            Color.gray.opacity(0.3)
                .frame(height: gate.isGrown ? 360 : 40)
                .frame(maxWidth: .infinity)
        }
    }

    struct Harness {
        let window: UIWindow
        let controller: ChatListViewController
        let scroll: UICollectionView
        let gate: GrowGate
    }

    func makeHarness(category: UIContentSizeCategory) async throws -> Harness {
        let gate = GrowGate()
        let controller = ChatListViewController()
        controller.rowView = { content in
            AnyView(Self.rowBody(content, gate: gate))
        }
        controller.safeAreaFrame = CGRect(x: 0, y: 100, width: 390, height: 600)
        controller.setSceneActive(true)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.traitOverrides.preferredContentSizeCategory = category
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.loadViewIfNeeded()
        window.layoutIfNeeded()
        let scroll = try #require(ConversationLayoutTests.findCollectionView(window))
        return Harness(window: window, controller: controller, scroll: scroll, gate: gate)
    }

    @ViewBuilder
    static func rowBody(_ content: ChatListRowContent, gate: GrowGate) -> some View {
        switch content {
        case .entry(let row, _):
            if case .item(let item) = row.entry {
                switch item {
                case .agentText(let text):
                    MarkdownView(blocks: Markdown.parse(text.markdown))
                case .user(let bubble):
                    Text(verbatim: bubble.text)
                        .padding(12)
                        .background(Color.blue.opacity(0.2), in: RoundedRectangle(cornerRadius: 18))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                default:
                    EmptyView()
                }
            }
        case .pending(let item):
            if item.id.hasPrefix("grow") {
                GrowingBlock(gate: gate)
            } else {
                Text(verbatim: item.text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            EmptyView()
        }
    }

    // MARK: - 內容

    static let streamDocument: String = {
        let code = "```swift\nlet value = 1\nfunc render() {\n    print(value)\n}\n```"
        return ["## 修正說明", ChatSelfSizingTests.table, ConversationLayoutTests.longText, code, ChatSelfSizingTests.table, ConversationLayoutTests.longText]
            .joined(separator: "\n\n")
    }()

    static func agentRow(_ id: String, _ markdown: String) -> (String, ChatListRowContent) {
        let row = ConversationRow(id: id, entry: .item(.agentText(AgentText(id: id, markdown: markdown, date: nil))))
        return (id, .entry(row, turnHeader: nil))
    }

    static func userRow(_ id: String, _ text: String) -> (String, ChatListRowContent) {
        let row = ConversationRow(id: id, entry: .item(.user(UserBubble(id: id, text: text, date: nil, imageCount: 0))))
        return (id, .entry(row, turnHeader: nil))
    }

    static func stepRow(_ id: String) -> (String, ChatListRowContent) {
        (id, .pending(PendingItem(id: id, text: "2 個步驟", kind: .offlineQueued)))
    }

    /// 一段對話:`turns` 輪(使用者、步驟、Agent 長回覆),可在指定位置插入會就地變高的 `grow` 列,
    /// 再接一則串流中的 Agent 訊息(已輸出 `streamLines` 行)與 `extra` 則後來追加的列。
    static func content(
        turns: Int, streamLines: Int?, extra: Int = 0, growAfterTurn: Int? = nil, editedMiddleLines: Int? = nil
    ) -> ChatListContent {
        var entries: [(String, ChatListRowContent)] = []
        let documentLines = streamDocument.components(separatedBy: "\n")
        for turn in 0..<turns {
            entries.append(userRow("user-\(turn)", "請修正第 \(turn) 個問題,並說明原因"))
            entries.append(stepRow("step-\(turn)"))
            var markdown = "第 \(turn) 輪的回覆:\n\n" + ConversationLayoutTests.longText
            if turn == turns / 2, let editedMiddleLines {
                markdown = documentLines.prefix(editedMiddleLines).joined(separator: "\n")
            }
            entries.append(agentRow("agent-\(turn)", markdown))
            if growAfterTurn == turn { entries.append(stepRow("grow-\(turn)")) }
        }
        if let streamLines {
            entries.append(userRow("user-stream", "接著做最後一件事"))
            entries.append(agentRow("agent-stream", documentLines.prefix(streamLines).joined(separator: "\n")))
        }
        for index in 0..<extra {
            entries.append(agentRow("agent-extra-\(index)", "追加的第 \(index) 則:\n\n" + ConversationLayoutTests.longText))
        }
        return ChatListContent(ids: entries.map(\.0), rows: Dictionary(uniqueKeysWithValues: entries))
    }

    // MARK: - 操作

    func settle(_ harness: Harness, maxSeconds: Double = 6) async throws {
        var stable = 0
        var last = (harness.scroll.contentSize.height, harness.scroll.contentOffset.y)
        let deadline = ContinuousClock.now + .seconds(maxSeconds)
        while stable < 8, ContinuousClock.now < deadline {
            try await chatListPause(.milliseconds(50))
            harness.window.layoutIfNeeded()
            let now = (harness.scroll.contentSize.height, harness.scroll.contentOffset.y)
            stable = now == last ? stable + 1 : 0
            last = now
        }
    }

    func scrollAsReader(_ harness: Harness, toY y: CGFloat) async throws {
        harness.controller.scrollViewWillBeginDragging(harness.scroll)
        let delegate = harness.scroll.delegate
        harness.scroll.delegate = nil
        harness.scroll.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        harness.window.layoutIfNeeded()
        harness.scroll.delegate = delegate
        harness.controller.scrollViewDidEndDragging(harness.scroll, willDecelerate: false)
        try await settle(harness)
    }

    func open(_ content: ChatListContent, category: UIContentSizeCategory) async throws -> Harness {
        let harness = try await makeHarness(category: category)
        harness.controller.update(content: content)
        try await settle(harness)
        return harness
    }

    func expectNoOverlap(_ harness: Harness, _ name: String) async throws {
        try await settle(harness)
        try await chatListPause(.seconds(1))
        let second = ChatListOverlapTests.layoutProblems(window: harness.window, scroll: harness.scroll)
        #expect(second.isEmpty, "\(name):落定後仍有 \(second.count) 項版面違規:\(second.prefix(6).joined(separator: "; "))")
    }

    static let totalLines = streamDocument.components(separatedBy: "\n").count

    // MARK: - Agent 串流(最後一則 Agent 訊息持續變長)

    @Test("串流:跟隨最新,最後一則 Agent 訊息逐行變長(XXXL)")
    func followingStreamingGrowth() async throws {
        let harness = try await open(Self.content(turns: 12, streamLines: 1), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        for lines in 2...Self.totalLines {
            harness.controller.update(content: Self.content(turns: 12, streamLines: lines))
            try await chatListPause(.milliseconds(120))
        }
        try await expectNoOverlap(harness, "followingStreaming")
    }

    @Test("串流:跟隨最新,最後一則變長的同時又追加新列(XXXL)")
    func followingStreamingWithAppends() async throws {
        let harness = try await open(Self.content(turns: 12, streamLines: 1), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        for lines in 2...Self.totalLines {
            let extra = lines > Self.totalLines / 2 ? (lines - Self.totalLines / 2) / 3 : 0
            harness.controller.update(content: Self.content(turns: 12, streamLines: lines, extra: extra))
            try await chatListPause(.milliseconds(120))
        }
        try await expectNoOverlap(harness, "followingStreamingAppends")
    }

    @Test("串流:跟隨最新(預設字級)")
    func followingStreamingGrowthDefaultSize() async throws {
        let harness = try await open(Self.content(turns: 12, streamLines: 1), category: .large)
        defer { harness.window.isHidden = true }
        for lines in 2...Self.totalLines {
            harness.controller.update(content: Self.content(turns: 12, streamLines: lines))
            try await chatListPause(.milliseconds(120))
        }
        try await expectNoOverlap(harness, "followingStreamingDefault")
    }

    @Test("串流:閱讀中(停在串流列附近),最後一則逐行變長(XXXL)")
    func readingStreamingGrowth() async throws {
        let harness = try await open(Self.content(turns: 12, streamLines: 1), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        try await scrollAsReader(harness, toY: harness.scroll.contentOffset.y - 500)
        for lines in 2...Self.totalLines {
            harness.controller.update(content: Self.content(turns: 12, streamLines: lines))
            try await chatListPause(.milliseconds(120))
        }
        try await expectNoOverlap(harness, "readingStreaming")
    }

    @Test("較早的列內容被換長(例如快取先顯示、主機補齊):跟隨最新(XXXL)")
    func earlierRowGrowsWhileFollowing() async throws {
        let harness = try await open(Self.content(turns: 12, streamLines: 3, editedMiddleLines: 3), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        for lines in stride(from: 6, through: Self.totalLines, by: 3) {
            harness.controller.update(content: Self.content(turns: 12, streamLines: 3, editedMiddleLines: lines))
            try await chatListPause(.milliseconds(150))
        }
        try await expectNoOverlap(harness, "earlierRowGrowsFollowing")
    }

    @Test("較早的列內容被換長:閱讀中,讀者在那一列之後(XXXL)")
    func earlierRowGrowsWhileReading() async throws {
        let harness = try await open(Self.content(turns: 12, streamLines: 3, editedMiddleLines: 3), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        try await scrollAsReader(harness, toY: harness.scroll.contentOffset.y - 2500)
        for lines in stride(from: 6, through: Self.totalLines, by: 3) {
            harness.controller.update(content: Self.content(turns: 12, streamLines: 3, editedMiddleLines: lines))
            try await chatListPause(.milliseconds(150))
        }
        try await expectNoOverlap(harness, "earlierRowGrowsReading")
    }

    // MARK: - `/branch`(#1577)

    /// `/branch` 後的內容:接得上的歷史(同一批訊息 id)加新分支的訊息,舊分支多出來的不見。
    /// 走與聊天相同的時間軸(`ConversationTimeline.reset`,讀回新 session 的快照就是整份換上)再交給真正的聊天列表。
    static func branchMessages(_ suffix: [String]) -> [TranscriptMessage] {
        let history = (0..<12).map { turn in
            TranscriptMessage(
                id: "h-\(turn)", role: turn.isMultiple(of: 2) ? .user : .assistant, date: nil,
                parts: [.text("第 \(turn) 則:\n\n" + ConversationLayoutTests.longText)])
        }
        return history + suffix.map {
            TranscriptMessage(id: $0, role: .assistant, date: nil, parts: [.text("\($0):\n\n" + ConversationLayoutTests.longText)])
        }
    }

    static func content(rows: [ConversationRow]) -> ChatListContent {
        ChatListContent(
            ids: rows.map(\.id), rows: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, .entry($0, turnHeader: nil)) }))
    }

    @Test("`/branch` 換成新 session 的內容:讀者正在看的那一列不動(XXXL)")
    func branchKeepsReaderRow() async throws {
        var timeline = ConversationTimeline()
        _ = timeline.reset(Self.branchMessages(["old-1", "old-2"]))
        let harness = try await open(Self.content(rows: timeline.rows), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        let reading = try #require(timeline.rowID(forMessageID: "h-5"))
        let y = try #require(harness.controller.screenY(ofRow: reading))
        try await scrollAsReader(harness, toY: harness.scroll.contentOffset.y + CGFloat(y) - 200)
        let before = try #require(harness.controller.screenY(ofRow: reading))

        _ = timeline.reset(Self.branchMessages(["new-1"]))
        harness.controller.update(content: Self.content(rows: timeline.rows))
        try await settle(harness)

        #expect(timeline.rowID(forMessageID: "old-1") == nil, "前提:舊分支的列真的拿掉了")
        let after = try #require(harness.controller.screenY(ofRow: reading))
        #expect(abs(after - before) < 1, "讀者看的列從 \(before) 動到 \(after)")
    }

    // MARK: - (d) 列內容沒變,hosted view 之後自己變高(圖片載入、展開)

    @Test("(d) 畫面上的圖片列載入後變高:跟隨最新(XXXL)")
    func hostedViewGrowsWhileFollowing() async throws {
        let harness = try await open(Self.content(turns: 6, streamLines: nil, growAfterTurn: 5), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        harness.gate.isGrown = true
        try await expectNoOverlap(harness, "hostedGrowsFollowing")
    }

    @Test("(d) 畫面上的圖片列載入後變高:閱讀中(XXXL)")
    func hostedViewGrowsWhileReading() async throws {
        let harness = try await open(Self.content(turns: 6, streamLines: nil, growAfterTurn: 3), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        let id = "grow-3"
        let target = try #require(harness.controller.screenY(ofRow: id))
        try await scrollAsReader(harness, toY: harness.scroll.contentOffset.y + CGFloat(target) - 200)
        harness.gate.isGrown = true
        try await expectNoOverlap(harness, "hostedGrowsReading")
    }

    /// 位移補償的守門:變高的列頂緣在可見頂端上方(但畫面上還有它的 cell)、讀者看的是它下面的列,
    /// 那一列變高後,讀者看的列在畫面上的位置不能動;而且位置是 layout 在同一次排版內補的,
    /// 控制器沒有事後改過 contentOffset(`programmaticOffsets` 不增加;事後還原會與手指拖動、慣性互相打架,ADR-0014)。
    @Test("(d) 畫面上的圖片列載入後變高:頂緣在可見頂端上方,讀者看的列不動、控制器不事後改位移(XXXL)")
    func hostedViewGrowsAboveReaderKeepsReaderRow() async throws {
        let harness = try await open(Self.content(turns: 6, streamLines: nil, growAfterTurn: 3), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        let growY = try #require(harness.controller.screenY(ofRow: "grow-3"))
        let top = Double(harness.scroll.adjustedContentInset.top)
        // 讓變高的列頂緣在可見頂端上方 20pt;它的 cell 仍在畫面上(列本身比 20pt 高)。
        try await scrollAsReader(harness, toY: harness.scroll.contentOffset.y + CGFloat(growY - top + 20))
        let readerBefore = try #require(harness.controller.screenY(ofRow: "agent-4"))
        let growBefore = try #require(harness.controller.screenY(ofRow: "grow-3"))
        #expect(growBefore < top, "前提:變高的列頂緣要在可見頂端上方(\(growBefore) vs \(top))")
        let before = (harness.scroll.contentOffset.y, harness.scroll.contentSize.height)
        harness.controller.sizingProbe.reset()
        harness.gate.isGrown = true
        let grew = await pollUntil { harness.scroll.contentSize.height > before.1 + 100 }
        #expect(grew, "前提:變高後內容高度要增加")
        try await settle(harness)
        let readerAfter = try #require(harness.controller.screenY(ofRow: "agent-4"))
        let after = (harness.scroll.contentOffset.y, harness.scroll.contentSize.height)
        #expect(abs(readerAfter - readerBefore) < 1, "讀者看的列從 \(readerBefore) 動到 \(readerAfter);offset/content \(before) -> \(after)")
        #expect(harness.controller.sizingProbe.counts.programmaticOffsets == 0, "控制器事後改了 contentOffset \(harness.controller.sizingProbe.counts.programmaticOffsets) 次")
    }

    /// 手指拖動、慣性中不能被打斷:這時 hosted view 變高,layout 只重排、不設 contentOffset(會被下一個觸控事件蓋掉、
    /// 與手勢互相打架)。這段時間讀者看的列可能差一小段(已知限制,見 ADR-0014),所以只守「不設位移」。
    @Test("(d) 手指拖動中圖片列變高:layout 與控制器都不設 contentOffset,內容仍重排(XXXL)")
    func hostedViewGrowsWhileUserDrivenDoesNotSetOffsetDirectly() async throws {
        let harness = try await open(Self.content(turns: 6, streamLines: nil, growAfterTurn: 3), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        let growY = try #require(harness.controller.screenY(ofRow: "grow-3"))
        let top = Double(harness.scroll.adjustedContentInset.top)
        try await scrollAsReader(harness, toY: harness.scroll.contentOffset.y + CGFloat(growY - top + 20))
        let before = harness.scroll.contentSize.height
        harness.controller.sizingProbe.reset()
        harness.controller.userDrivenForTesting = true
        harness.gate.isGrown = true
        let grew = await pollUntil { harness.scroll.contentSize.height > before + 100 }
        #expect(grew, "前提:變高後內容高度要增加")
        harness.controller.userDrivenForTesting = false
        try await settle(harness)
        let counts = harness.controller.sizingProbe.counts
        #expect(counts.directOffsetSets == 0, "拖動中 layout 直接設了 contentOffset \(counts.directOffsetSets) 次")
        #expect(counts.programmaticOffsets == 0, "拖動中控制器改了 contentOffset \(counts.programmaticOffsets) 次")
    }

    /// 跟隨最新的位移補償守門:畫面上的列變高後,最後一列的底緣不能動,
    /// 而且是 layout 在同一次排版內補的(控制器沒有為了重新貼底而改 contentOffset)。
    /// 沒有補償時,內容變高會讓畫面往上漂,要靠定位事後再貼底(`programmaticOffsets` 增加)。
    /// (畫面外的列沒有 hosted view,不會自己變高,所以變高的是畫面上、也是最後的那一列。)
    @Test("(d) 畫面上的圖片列載入後變高:跟隨最新時最後一列底緣不動、控制器不事後貼底(XXXL)")
    func hostedViewGrowsWhileFollowingKeepsLastRowBottom() async throws {
        let harness = try await open(Self.content(turns: 6, streamLines: nil, growAfterTurn: 5), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        let heightBefore = harness.scroll.contentSize.height
        harness.controller.sizingProbe.reset()
        harness.gate.isGrown = true
        let grew = await pollUntil { harness.scroll.contentSize.height > heightBefore + 100 }
        #expect(grew, "前提:變高後內容高度要增加")
        try await settle(harness)
        let inset = harness.scroll.adjustedContentInset
        let gap = harness.scroll.contentSize.height + inset.bottom - (harness.scroll.contentOffset.y + harness.scroll.bounds.height)
        #expect(abs(gap) < 1, "變高後離底 \(gap)pt")
        let counts = harness.controller.sizingProbe.counts
        #expect(counts.programmaticOffsets == 0, "控制器為了重新貼底改了 contentOffset \(counts.programmaticOffsets) 次(layout 補償沒做到?)")
    }

    @Test("(d) 畫面上的圖片列載入後變高,同時 Agent 還在串流(跟隨最新,XXXL)")
    func hostedViewGrowsDuringStreaming() async throws {
        let harness = try await open(Self.content(turns: 6, streamLines: 1, growAfterTurn: 5), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        for lines in 2...Self.totalLines {
            harness.controller.update(content: Self.content(turns: 6, streamLines: lines, growAfterTurn: 5))
            if lines == Self.totalLines / 2 { harness.gate.isGrown = true }
            try await chatListPause(.milliseconds(120))
        }
        try await expectNoOverlap(harness, "hostedGrowsStreaming")
    }
}
#endif
