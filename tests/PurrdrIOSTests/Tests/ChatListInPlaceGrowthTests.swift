#if os(iOS)
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import PurrdrAgentFeatures
@testable import PurrdrCore
@testable import PurrdrFeatures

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
    /// 那一列變高後,讀者看的列在畫面上的位置不能動(補償在 `remeasureRows` 的同一個失效 context 內給出)。
    @Test("(d) 畫面上的圖片列載入後變高:頂緣在可見頂端上方,讀者看的列不動(XXXL)")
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
        harness.gate.isGrown = true
        try await settle(harness)
        try await chatListPause(.seconds(1))
        let readerAfter = try #require(harness.controller.screenY(ofRow: "agent-4"))
        let after = (harness.scroll.contentOffset.y, harness.scroll.contentSize.height)
        #expect(abs(readerAfter - readerBefore) < 1, "讀者看的列從 \(readerBefore) 動到 \(readerAfter);offset/content \(before) -> \(after);grow \(growBefore) -> \(String(describing: harness.controller.screenY(ofRow: "grow-3")))")
    }

    /// 跟隨最新的位移補償守門:畫面上的列變高後仍貼著底部(最後一列的底緣停在可見底緣)。
    @Test("(d) 畫面上的圖片列載入後變高:跟隨最新時仍貼底(XXXL)")
    func hostedViewGrowsWhileFollowingStaysAtBottom() async throws {
        let harness = try await open(Self.content(turns: 6, streamLines: nil, growAfterTurn: 5), category: Self.xxxl)
        defer { harness.window.isHidden = true }
        func gapToBottom() -> CGFloat {
            let inset = harness.scroll.adjustedContentInset
            return harness.scroll.contentSize.height + inset.bottom - (harness.scroll.contentOffset.y + harness.scroll.bounds.height)
        }
        #expect(abs(gapToBottom()) < 1, "前提:一開始貼底(\(gapToBottom()))")
        harness.gate.isGrown = true
        try await settle(harness)
        try await chatListPause(.seconds(1))
        #expect(abs(gapToBottom()) < 1, "變高後離底 \(gapToBottom())pt")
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
