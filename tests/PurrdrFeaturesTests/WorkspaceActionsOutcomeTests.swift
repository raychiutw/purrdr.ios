import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrDemo
import PurrdrTestSupport
import Testing

/// Workspace／Tab 改名、關閉與建立 worktree 沒收到回覆(#1735):照實說不確定有沒有完成、不自動再送、重讀列表;
/// 確定沒有送出時說可以再試;關閉結果不明時釘選與靜音先保留,讀到已關閉才清。
@MainActor
@Suite("Workspace 操作:結果不明與沒有送出")
struct WorkspaceActionsOutcomeTests {
    nonisolated static let unknown = "No reply from the host, so it’s not certain this finished. Purrdr won’t send it again."
    nonisolated static let notSent = "This wasn’t sent. You can try again."

    enum Change: CaseIterable, Sendable {
        case renameWorkspace, renameTab, closeTab, closeWorkspace, worktree

        var operation: FakeHostConnection.Operation {
            switch self {
            case .renameWorkspace: .workspaceRename
            case .renameTab: .tabRename
            case .closeTab: .tabClose
            case .closeWorkspace: .workspaceClose
            case .worktree: .worktreeCreate
            }
        }

        @MainActor func run(_ model: WorkspaceActionsModel) async {
            switch self {
            case .renameWorkspace: _ = await model.rename(workspaceID: "w1", to: "new")
            case .renameTab: _ = await model.renameTab(tabID: "w1:t1", to: "new")
            case .closeTab: await model.closeTab(tabID: "w1:t1", sessionIDs: ["s1"])
            case .closeWorkspace: await model.close(workspaceID: "w1", sessionIDs: ["s1"])
            case .worktree: _ = await model.createWorktree(from: "w1", branch: "fix")
            }
        }

        @MainActor func shownText(_ model: WorkspaceActionsModel) -> String? {
            switch self {
            case .renameWorkspace, .renameTab: model.renameError
            case .closeTab, .closeWorkspace: model.actionError?.text
            case .worktree: model.worktreeError?.text
            }
        }
    }

    static func model(
        _ connection: FakeHostConnection, store: InMemoryChatPreferencesStore = InMemoryChatPreferencesStore(),
        counter: WorkspaceActionsModelTests.RefreshCounter = .init()
    ) -> WorkspaceActionsModel {
        WorkspaceActionsModel(client: HerdrClient(connection: connection), preferences: store, refresh: { counter.count += 1 })
    }

    @Test("送出後沒收到回覆:說不確定、不再送、重讀列表", arguments: Change.allCases)
    func outcomeUnknown(change: Change) async {
        let connection = FakeHostConnection()
        await connection.stub(change.operation, failure: HostRequestOutcomeUnknown(cause: HostServiceError.connectionLost))
        let counter = WorkspaceActionsModelTests.RefreshCounter()
        let model = Self.model(connection, counter: counter)

        await change.run(model)

        #expect(change.shownText(model) == Self.unknown)
        #expect(await connection.requests.count == 1)
        #expect(counter.count == 1)
    }

    @Test("確定沒有送出:說沒有送出、可以再試", arguments: Change.allCases)
    func notSent(change: Change) async {
        let connection = FakeHostConnection()
        await connection.stub(change.operation, failure: HostRequestNotSent(cause: HostServiceError.unreachable))
        let model = Self.model(connection)

        await change.run(model)

        #expect(change.shownText(model) == Self.notSent)
        if change == .closeTab {
            // 操作記錄要記真正的原因,不是外層的包裝型別。
            #expect(model.actionError?.descriptor == ErrorDescriptor(HostServiceError.unreachable))
        }
    }

    @Test("沒送出的原因重試沒有用(要重新配對、更新 App、開啟 Tailscale)時,照原本的說明", arguments: [
        HostServiceError.deviceTokenRevoked, .protocolVersionUnsupported(supported: [99]), .notOnTailnet,
    ])
    func notSentNeedsAnotherStep(cause: HostServiceError) async {
        let connection = FakeHostConnection()
        await connection.stub(.tabClose, failure: HostRequestNotSent(cause: cause))
        let model = Self.model(connection)

        await model.closeTab(tabID: "w1:t1", sessionIDs: [])

        #expect(model.actionError?.text == HostErrorText.hostServiceMessage(cause))
    }

    @Test("關閉結果不明:釘選與靜音先保留;讀到的列表裡還在就不動,不在了才清")
    func closeKeepsPreferencesUntilConfirmed() async {
        let connection = FakeHostConnection()
        await connection.stub(.tabClose, failure: HostRequestOutcomeUnknown(cause: HostServiceError.connectionLost))
        let store = InMemoryChatPreferencesStore()
        let model = Self.model(connection, store: store)
        model.togglePin(sessionID: "s1")
        model.toggleMute(sessionID: "s1")

        await model.closeTab(tabID: "w1:t1", sessionIDs: ["s1"])

        #expect(model.isPinned(sessionID: "s1"))
        #expect(model.isMuted(sessionID: "s1"))
        #expect(!model.isRecentlyClosed(tabID: "w1:t1"))

        let tab = Tab(id: "w1:t1", workspaceID: "w1", number: 1, label: nil)
        model.confirmCloses(with: HostSnapshot(version: "1", workspaces: [], agents: [], tabs: [tab]))
        #expect(model.isPinned(sessionID: "s1"))

        model.confirmCloses(with: HostSnapshot(version: "1", workspaces: [], agents: [], tabs: []))
        #expect(!model.isPinned(sessionID: "s1"))
        #expect(!store.load().muted.contains("s1"))
    }

    @Test("herdr 沒好的列表不能當成已關閉")
    func unreadyHostDoesNotConfirm() async {
        let connection = FakeHostConnection()
        await connection.stub(.workspaceClose, failure: HostRequestOutcomeUnknown(cause: HostServiceError.connectionLost))
        let model = Self.model(connection)
        model.togglePin(sessionID: "s1")
        await model.close(workspaceID: "w1", sessionIDs: ["s1"])

        var snapshot = HostSnapshot(version: "1", workspaces: [], agents: [], tabs: [])
        snapshot.herdrUnreadiness = .notRunning
        model.confirmCloses(with: snapshot)

        #expect(model.isPinned(sessionID: "s1"))
    }

    @Test("Demo 主機演得出沒有回覆:改名「no reply」有改到但說不確定;再關閉它,讀到列表後清掉本機的釘選")
    func demoHostNoReply() async throws {
        let host = DemoHost()
        let hosts = HostsModel(
            store: MemoryHostStore(), demoChannel: host, demoHostService: DemoHostServiceTransport(host: host),
            makeChannel: ChannelFactory().make)
        hosts.load()
        hosts.enterDemoMode()
        let member = hosts.member(for: .demo)
        await member.list.load()
        let actions = member.actions

        _ = await actions.renameTab(tabID: "w3:t1", to: "no reply")
        #expect(actions.renameError == Self.unknown)
        #expect(member.list.snapshot?.tabs.first { $0.id == "w3:t1" }?.label == "no reply")

        actions.togglePin(sessionID: "pinned-before-close")
        await actions.closeTab(tabID: "w3:t1", sessionIDs: ["pinned-before-close"])

        #expect(actions.actionError?.text == Self.unknown)
        #expect(member.list.snapshot?.tabs.contains { $0.id == "w3:t1" } == false)
        #expect(!actions.isPinned(sessionID: "pinned-before-close"))

        _ = await actions.createWorktree(from: "w1", branch: "no-reply")
        #expect(actions.worktreeError?.text == Self.unknown)
    }
}
