#if os(iOS)
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import SwiftUI
import Testing
import UIKit
@testable import PurrdrFeatures

/// 一個開著的聊天只建一次 model 與初始終端機(#1715):父層重算不再建立,換聊天才建新的。
@Suite(.serialized)
@MainActor
struct ChatModelLifetimeTests {
    @Observable final class Parent {
        var rebuilds = 0
        var chat = "w1:p1"
    }

    private final class Counter {
        var models = 0
        var terminals = 0
        var applied = 0
    }

    private static func conversation(_ pane: String) -> ConversationModel {
        let connection = FakeHostConnection()
        return ConversationModel(
            client: HerdrClient(connection: connection), transcripts: TranscriptReader(connection: connection),
            paneID: pane, knownSessionID: nil,
            knownAgent: Agent(paneID: pane, workspaceID: "w1", kind: "claude", status: .idle), cache: InMemoryConversationCache())
    }

    private static func terminal(_ pane: String) -> PaneTerminalModel {
        PaneTerminalModel(client: PaneTerminalClient(connection: FakeHostConnection()), paneID: pane, title: pane)
    }

    /// 扮演對話欄:每次重算都用全新的閉包重建內容。
    private struct ParentView<Content: View>: View {
        let parent: Parent
        let applied: (Int) -> Void
        let content: (String, Int) -> Content

        var body: some View {
            content(parent.chat, parent.rebuilds)
                .id(parent.chat)
                .onChange(of: parent.rebuilds) { _, value in applied(value) }
        }
    }

    private func host(_ view: some View) throws -> UIWindow {
        let windowType: UIView.Type = UIWindow.self
        let window = try #require(windowType.init(frame: CGRect(x: 0, y: 0, width: 402, height: 874)) as? UIWindow)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }

    private func rebuild(_ parent: Parent, _ counter: Counter, in window: UIWindow) async {
        let round = parent.rebuilds + 1
        parent.rebuilds = round
        #expect(await pollUntil { counter.applied == round }, "外層的更新沒有套用,這條測試量不到東西")
        window.layoutIfNeeded()
    }

    @Test("聊天:第一幀就建好;父層重算不再建立,換聊天才建新的", arguments: [ChatPaneMode.chat, .terminal])
    func conversationIsCreatedOnce(_ mode: ChatPaneMode) async throws {
        let parent = Parent()
        let counter = Counter()
        let window = try host(ParentView(parent: parent, applied: { counter.applied = $0 }) { pane, round in
            ConversationScreen(
                model: { _ = round; counter.models += 1; return Self.conversation(pane) }(),
                makeTerminal: { id, _, _ in counter.terminals += 1; return Self.terminal(id) },
                initialMode: mode)
        })
        defer { window.isHidden = true }
        let terminals = mode == .terminal ? 1 : 0
        // 沒有任何 await:第一幀就要有 model,不能先閃空白。
        #expect(counter.models == 1)
        #expect(counter.terminals == terminals)

        await rebuild(parent, counter, in: window)
        await rebuild(parent, counter, in: window)
        #expect(counter.models == 1)
        #expect(counter.terminals == terminals)

        parent.chat = "w1:p2"
        #expect(await pollUntil { counter.models == 2 }, "換聊天沒有建新的 model")
        #expect(counter.terminals == terminals * 2)
    }

    @Test("Pane 終端機畫面:父層重算不再建立")
    func paneTerminalIsCreatedOnce() async throws {
        let parent = Parent()
        let counter = Counter()
        let window = try host(ParentView(parent: parent, applied: { counter.applied = $0 }) { pane, round in
            PaneTerminalScreen(model: { _ = round; counter.terminals += 1; return Self.terminal(pane) }())
        })
        defer { window.isHidden = true }
        #expect(counter.terminals == 1)

        await rebuild(parent, counter, in: window)
        await rebuild(parent, counter, in: window)
        #expect(counter.terminals == 1)

        parent.chat = "w1:p2"
        #expect(await pollUntil { counter.terminals == 2 }, "換 Pane 沒有建新的 model")
    }
}
#endif
