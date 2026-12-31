import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrTestSupport
import Testing

@MainActor
@Suite("重開 app 回到上次開著的聊天(#1707)")
struct LastChatRestoreTests {
    nonisolated private static let paneID = "w1:p1"

    private static var chat: ChatRoute { ChatRoute(host: .host(HostsModelTests.studio.id), paneID: paneID) }

    nonisolated private static func snapshot(agents: Bool = true, herdrReady: Bool = true, panes: [Pane] = []) -> HostSnapshot {
        var snapshot = HostSnapshot(
            version: "0.9.5", agents: agents ? [Agent(paneID: paneID, workspaceID: "w1", kind: "claude", status: .working)] : [], panes: panes)
        if !herdrReady { snapshot.herdrUnreadiness = .notRunning }
        return snapshot
    }

    nonisolated private static func sourceSnapshot(_ state: AgentSourceStatus.State) -> HostSnapshot {
        var snapshot = snapshot(agents: false)
        snapshot.agentSources = [AgentSourceStatus(id: "orca", name: "Orca", state: state)]
        return snapshot
    }

    /// 一次啟動:存放處裡已有 `saved`,快照依序回 `replies`(`nil` 是讀不到)。
    private static func launch(
        saved: ChatRoute?, replies: [HostSnapshot?] = [snapshot()], store: InMemoryLastChatStore? = nil,
        subscribes: Bool = false
    ) async -> (navigation: TopNavigationModel, hosts: HostsModel, store: InMemoryLastChatStore) {
        let host = FakeHostConnection()
        for reply in replies {
            if let reply {
                await host.stub(.snapshot, reply)
            } else {
                await host.stub(.snapshot, failure: SSHConnectionError.timedOut)
            }
        }
        if subscribes { await host.expectSubscription() }
        let store = store ?? InMemoryLastChatStore(saved)
        let hostStore = MemoryHostStore()
        hostStore.hosts = [HostsModelTests.studio]
        let channels = BridgesByAddress(["studio-mac": host])
        let hosts = HostsModel(
            store: hostStore, demoChannel: InertHostChannel(), hostService: channels.access(), lastChat: store,
            makeChannel: channels.make)
        hosts.load()
        let navigation = TopNavigationModel(hosts: hosts)
        navigation.pushesChatsOnPath = true
        return (navigation, hosts, store)
    }

    @Test("上次開著聊天:回到那個聊天;主機確認它還在就留著")
    func restoresOpenChat() async {
        let app = await Self.launch(saved: Self.chat)

        app.navigation.restoreLastChat()
        #expect(app.navigation.selectedChat == Self.chat)
        #expect(app.navigation.chatsPath == [.chat(Self.chat)])
        await app.navigation.restoredChatCheck?.value

        #expect(app.navigation.selectedChat == Self.chat)
        #expect(app.store.load() == Self.chat)
    }

    @Test("寬視窗(iPad 雙欄):選取回到對話欄,不放進路徑")
    func restoresSelectionInSplitView() async {
        let app = await Self.launch(saved: Self.chat)
        app.navigation.pushesChatsOnPath = false

        app.navigation.restoreLastChat()

        #expect(app.navigation.selectedChat == Self.chat)
        #expect(app.navigation.chatsPath.isEmpty)
    }

    @Test("開聊天就記下;返回列表就清掉,下次仍回列表")
    func remembersWhereUserStopped() async {
        let app = await Self.launch(saved: nil)

        app.navigation.openChat(Self.chat)
        #expect(app.store.load() == Self.chat)
        app.navigation.back()
        #expect(app.store.load() == nil)
    }

    @Test("Demo 模式的聊天不記,也不清掉原本記的", arguments: [HostSelection.demo, .host(UUID())])
    func demoChatsAreNotRemembered(demoHost: HostSelection) async {
        let app = await Self.launch(saved: nil)
        app.navigation.openChat(Self.chat)
        app.navigation.startDemoMode(hosts: app.hosts)

        // 範例主機:Demo 主機與示範主機。
        app.navigation.openChat(ChatRoute(host: demoHost, paneID: "w1:p1"))

        #expect(app.store.load() == Self.chat)
    }

    @Test("終端機 Pane 不是聊天:不記")
    func terminalPanesAreNotRemembered() async {
        let shell = Pane(id: "w1:p2", workspaceID: "w1", tabID: "w1:t2")
        let app = await Self.launch(saved: nil, replies: [Self.snapshot(panes: [shell])])
        await app.hosts.member(for: Self.chat.host).list.updates.load()
        app.navigation.openChat(Self.chat)

        app.navigation.openChat(ChatRoute(host: Self.chat.host, paneID: shell.id))

        #expect(app.store.load() == nil)
    }

    @Test("主機已移除:停在列表,記的也清掉")
    func removedHostStaysOnList() async {
        let app = await Self.launch(saved: ChatRoute(host: .host(UUID()), paneID: Self.paneID))

        app.navigation.restoreLastChat()

        #expect(app.navigation.selectedChat == nil)
        #expect(app.navigation.chatsPath.isEmpty)
        #expect(app.store.load() == nil)
    }

    @Test("這次讀不到主機清單:停在列表,記錄留著(下次讀得到再回去)")
    func unreadableHostListKeepsRecord() {
        let store = InMemoryLastChatStore(Self.chat)
        let hosts = HostsModel(
            store: UnreadableHostStore(), demoChannel: InertHostChannel(), hostService: BridgesByAddress([:]).access(), lastChat: store,
            makeChannel: BridgesByAddress([:]).make)
        hosts.load()
        let navigation = TopNavigationModel(hosts: hosts)

        navigation.restoreLastChat()

        #expect(navigation.selectedChat == nil)
        #expect(store.load() == Self.chat)
    }

    @Test("聊天已關閉:回列表,不跳任何說明", arguments: [
        snapshot(agents: false), snapshot(agents: false, panes: [Pane(id: paneID, workspaceID: "w1", tabID: "w1:t1")]),
    ])
    func closedChatReturnsToList(snapshot: HostSnapshot) async {
        let app = await Self.launch(saved: Self.chat, replies: [snapshot])

        app.navigation.restoreLastChat()
        await app.navigation.restoredChatCheck?.value

        #expect(app.navigation.selectedChat == nil)
        #expect(app.navigation.chatsPath.isEmpty)
        #expect(!app.navigation.pushedChatIsGone)
        #expect(app.store.load() == nil)
    }

    @Test("herdr 還沒準備好:不能當成已關閉")
    func unreadyHerdrDoesNotDecide() {
        #expect(!Self.snapshot(agents: false, herdrReady: false).hasNoChat(paneID: Self.paneID))
    }

    @Test("主機還沒連上:停在聊天,之後連上發現已關閉才回列表")
    func decidesAfterConnecting() async {
        let app = await Self.launch(saved: Self.chat, replies: [nil, Self.snapshot(agents: false)])

        app.navigation.restoreLastChat()
        #expect(app.navigation.selectedChat == Self.chat)
        await app.navigation.restoredChatCheck?.value

        #expect(app.navigation.selectedChat == nil)
    }

    @Test("主機一直連不上:使用者照常回列表、開別的聊天,確認跟著結束")
    func offlineDoesNotBlockUser() async {
        let app = await Self.launch(saved: Self.chat, replies: [nil])
        app.navigation.restoreLastChat()
        #expect(app.navigation.selectedChat == Self.chat)

        app.navigation.back()
        await app.navigation.restoredChatCheck?.value

        #expect(app.navigation.selectedChat == nil)
        #expect(app.store.load() == nil)
    }

    @Test("還原前使用者已經自己開了別的、換了 tab 或進了版面圖:不還原", arguments: ["chat", "back", "tab", "newChat"])
    func userActionWins(action: String) async {
        let app = await Self.launch(saved: Self.chat)
        let other = ChatRoute(host: Self.chat.host, paneID: "w9:p9")
        switch action {
        case "chat": app.navigation.openChat(other)
        case "back": app.navigation.openChat(other); app.navigation.back()
        case "tab": app.navigation.tab = .files
        default: app.navigation.openNewItem()
        }
        let before = app.navigation.selectedChat

        app.navigation.restoreLastChat()

        #expect(app.navigation.selectedChat == before)
    }

    @Test("連結先到:以連結為準", arguments: ["purrdr://chats", "purrdr://settings"])
    func linkBeforeRestoreWins(link: String) async throws {
        let app = await Self.launch(saved: Self.chat)

        app.navigation.openExternal(try #require(URL(string: link)))
        app.navigation.restoreLastChat()

        #expect(app.navigation.selectedChat == nil)
    }

    @Test("「聊天列表」連結晚到:收起剛還原的聊天")
    func chatsLinkAfterRestoreShowsList() async throws {
        let app = await Self.launch(saved: Self.chat)
        app.navigation.restoreLastChat()

        app.navigation.openExternal(try #require(URL(string: "purrdr://chats")))

        #expect(app.navigation.selectedChat == nil)
        #expect(app.navigation.chatsPath.isEmpty)
    }

    @Test("啟動階段已經過了(進過背景、或使用者自己操作過):之後的「聊天列表」連結不收起聊天", arguments: ["background", "tab"])
    func chatsLinkLongAfterLaunchKeepsChat(event: String) async throws {
        let app = await Self.launch(saved: Self.chat)
        app.navigation.restoreLastChat()
        if event == "background" {
            app.navigation.enteredBackground()
        } else {
            app.navigation.tab = .files
        }

        app.navigation.openExternal(try #require(URL(string: "purrdr://chats")))

        #expect(app.navigation.selectedChat == Self.chat)
        #expect(app.store.load() == Self.chat)
        app.navigation.back()
    }

    @Test("第一份快照還下不了結論(herdr 或來源沒就緒):繼續看,能確定已關閉才回列表", arguments: [
        (paneID, snapshot(agents: false, herdrReady: false), snapshot(agents: false)),
        ("orca:1", sourceSnapshot(.notRunning), sourceSnapshot(.available)),
    ])
    func keepsCheckingUntilConclusive(pane: String, first: HostSnapshot, later: HostSnapshot) async {
        let chat = ChatRoute(host: Self.chat.host, paneID: pane)
        let app = await Self.launch(saved: chat, replies: [first, later], subscribes: true)

        app.navigation.restoreLastChat()
        await app.navigation.restoredChatCheck?.value

        #expect(app.navigation.selectedChat == nil)
    }

    @Test("通知先到、只開 app(測試通知):不還原")
    func pushBeforeRestoreWins() async throws {
        let app = await Self.launch(saved: Self.chat)
        let route = try #require(PushRoute(userInfo: ["aps": [:], "pairing": "abc", "event": PushRoute.testEvent]))

        app.navigation.openPush(route, hosts: app.hosts)
        app.navigation.restoreLastChat()

        #expect(app.navigation.selectedChat == nil)
    }

    @Test("iPad 多視窗:只有第一個視窗還原;另一個視窗停在列表不清掉記錄")
    func onlyFirstWindowRestores() async {
        let app = await Self.launch(saved: Self.chat)
        app.navigation.restoreLastChat()

        let second = TopNavigationModel(hosts: app.hosts)
        second.restoreLastChat()
        #expect(second.selectedChat == nil)

        let other = ChatRoute(host: Self.chat.host, paneID: "w9:p9")
        second.openChat(other)
        app.navigation.selectedChat = nil
        #expect(app.store.load() == other)
    }

    @Test("存放處只存主機與 Pane 識別,重新讀得回來")
    func userDefaultsStoresIdentifiersOnly() throws {
        let suite = "LastChatRestoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        UserDefaultsLastChatStore(defaults: defaults).save(Self.chat)

        #expect(defaults.dictionary(forKey: "lastOpenChat") as? [String: String]
            == ["host": HostsModelTests.studio.id.uuidString, "pane": Self.paneID])
        #expect(UserDefaultsLastChatStore(defaults: defaults).load() == Self.chat)
        UserDefaultsLastChatStore(defaults: defaults).save(nil)
        #expect(UserDefaultsLastChatStore(defaults: defaults).load() == nil)
    }
}

@MainActor
private final class UnreadableHostStore: HostStore {
    func loadHosts() throws -> [HostConfiguration] { throw CocoaError(.fileReadNoPermission) }
    func save(_ host: HostConfiguration) throws {}
    func delete(_ id: UUID) throws {}
}
