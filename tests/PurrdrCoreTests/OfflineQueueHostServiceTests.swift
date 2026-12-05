import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrDemo
import PurrdrHTTPS
import Testing

/// 離線佇列走主機服務(#781):連線恢復只送一次、session 或 pane 不合就保留不送、等待回答的 Agent 不被塞訊息。
/// 經 `HTTPSHostConnection` 與 Demo 主機服務(與真主機同一份協定),補送是正式的 `SafeSend`。
@MainActor
@Suite("離線佇列:主機服務連線", .timeLimit(.minutes(1)))
struct OfflineQueueHostServiceTests {
    private static let ledgerPane = "w1:p1"
    private static let ledgerSession = "d3m0d3m0-0000-4000-8000-000000000001"
    private static let weatherPane = "w2:p1"
    private static let ledgerLocation = TranscriptLocation(locator: .claude, reference: .id(ledgerSession), cwd: "/Users/demo/ledger")

    private struct Rig {
        let connection: HTTPSHostConnection
        let queue: OfflineQueue
        let attempts: Attempts
    }

    @MainActor
    private final class Attempts {
        var count = 0
    }

    private func makeRig() -> Rig {
        let connection = HTTPSHostConnection(
            transport: DemoHostServiceTransport(host: DemoHost(sleep: { _ in })), deviceToken: { "demo-device-token" })
        let client = HerdrClient(connection: connection)
        let attempts = Attempts()
        let queue = OfflineQueue(host: "demo", store: InMemoryOfflineQueueStore()) { text, destination in
            attempts.count += 1
            return await SafeSend(client: client).send(text, to: destination)
        }
        return Rig(connection: connection, queue: queue, attempts: attempts)
    }

    private func prompt(_ text: String, pane: String = ledgerPane, session: String? = ledgerSession) -> OutgoingPrompt {
        OutgoingPrompt(text: text, paneID: pane, expectedSession: session, createdAt: Date(), workspaceID: nil)
    }

    /// 主機的對話(聊天通道)裡含這段文字的訊息數。
    private func linesContaining(_ text: String, on connection: HTTPSHostConnection) async throws -> Int {
        let file = try await connection.locateTranscript(Self.ledgerLocation)
        let stream = try await connection.openConversation(path: file.path, limit: ConversationLimits.maximumLimit, maxBytes: nil, cursor: nil)
        await connection.closeConversation(streamID: stream.streamID)
        return ConversationPageDecoding.messages(in: stream.page).count { message in
            message.parts.contains { if case .text(let body) = $0 { body.contains(text) } else { false } }
        }
    }

    @Test("連線恢復:排隊的訊息只送一次,重複收到列表也不重送")
    func deliversExactlyOnceAfterReconnect() async throws {
        let rig = makeRig()
        rig.queue.enqueue(prompt("只送一次的訊息"))
        let snapshot = try await rig.connection.readSnapshot()

        rig.queue.receive(snapshot)
        rig.queue.receive(snapshot)
        await rig.queue.waitUntilIdle()
        rig.queue.receive(snapshot)
        await rig.queue.waitUntilIdle()

        #expect(rig.queue.entries.isEmpty)
        #expect(rig.attempts.count == 1)
        #expect(try await linesContaining("只送一次的訊息", on: rig.connection) == 1)
    }

    @Test("session 不合:不送、留在佇列並標示對話已變更")
    func mismatchedSessionIsKept() async throws {
        let rig = makeRig()
        rig.queue.enqueue(prompt("別的對話的訊息", session: "00000000-0000-4000-8000-0000000000ff"))

        await rig.queue.reconcile(with: try await rig.connection.readSnapshot())

        #expect(rig.attempts.count == 0)
        #expect(rig.queue.entries.map(\.problem) == [.conversationChanged])
        #expect(try await linesContaining("別的對話的訊息", on: rig.connection) == 0)
    }

    @Test("pane 已不是那個 Agent(找不到):不送、留在佇列")
    func missingPaneIsKept() async throws {
        let rig = makeRig()
        rig.queue.enqueue(prompt("給已消失的 pane", pane: "w9:p9"))

        await rig.queue.reconcile(with: try await rig.connection.readSnapshot())

        #expect(rig.attempts.count == 0)
        #expect(rig.queue.entries.count == 1)
        #expect(rig.queue.entries.first?.problem == .conversationChanged)
    }

    @Test("Agent 正在等你回答:不補送訊息,標「在等你回答」留在佇列")
    func blockedAgentIsNotSentTo() async throws {
        let rig = makeRig()
        rig.queue.enqueue(prompt("不能插進核准的訊息", pane: Self.weatherPane, session: nil))

        await rig.queue.reconcile(with: try await rig.connection.readSnapshot())

        #expect(rig.queue.entries.first?.problem == .needsAnswer)
    }
}
