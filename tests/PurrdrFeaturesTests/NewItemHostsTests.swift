import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrDemo
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import Synchronization
import Testing

/// 新增表單的第一格:哪些主機能新增這一種、能不能選、原因(#1741)。來源用虛構名稱:只看主機回報的能力,不認工具名稱。
@Suite("新增表單:哪些主機能新增")
struct NewItemSupportTests {
    static func herdr(_ state: ADEStatus.State, version: String? = "0.9.5") -> HostADEs {
        HostADEs(reported: [ADEStatus(id: "herdr", name: "herdr", state: state, version: version)], link: .init())
    }

    static let catalog = CreationCatalog(sources: [
        CreationSource(id: "nimbus", name: "Nimbus", offers: [
            CreationOffer(kind: .project), CreationOffer(kind: .bot), CreationOffer(kind: .botGroup, unavailable: .featureDisabled),
        ])
    ])

    struct Case: CustomTestStringConvertible, Sendable {
        var name: String
        var kind: NewItemKind
        var facts: NewItemHostFacts
        var expected: NewItemSupport
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        .init(name: "聊天:工具可用", kind: .chat, facts: .init(link: .connected, ades: herdr(.available)), expected: .available),
        .init(name: "聊天:沒裝工具,不列", kind: .chat, facts: .init(link: .connected, ades: herdr(.notInstalled, version: nil)), expected: .absent),
        .init(name: "聊天:工具沒啟動", kind: .chat, facts: .init(link: .connected, ades: herdr(.notRunning)),
              expected: .unavailable(.toolNotReady(name: "herdr"))),
        .init(name: "聊天:工具太舊", kind: .chat, facts: .init(link: .connected, ades: herdr(.available, version: "0.9.0")),
              expected: .unavailable(.toolTooOld(name: "herdr"))),
        .init(name: "聊天:工具清單還在讀", kind: .chat, facts: .init(link: .connected), expected: .reading),
        .init(name: "聊天:連線中", kind: .chat, facts: .init(link: .connecting, hasConnected: false), expected: .reading),
        .init(name: "離線、沒讀到過:列出附原因", kind: .bot, facts: .init(link: .offline, hasConnected: false),
              expected: .unavailable(.offline)),
        .init(name: "離線、之前有工具:列出附原因", kind: .chat, facts: .init(link: .offline, ades: herdr(.available)),
              expected: .unavailable(.offline)),
        .init(name: "離線、之前就沒有工具:不列", kind: .chat, facts: .init(link: .offline, ades: herdr(.notInstalled, version: nil)),
              expected: .absent),
        .init(name: "離線、之前就沒有來源:Bot 不列", kind: .bot, facts: .init(link: .offline), expected: .absent),
        .init(name: "要更新主機服務", kind: .chat, facts: .init(link: .connected, needsHostServiceUpdate: true, ades: herdr(.available)),
              expected: .unavailable(.hostServiceUpdate)),
        .init(name: "還沒配對", kind: .chat, facts: .init(link: .needsPairing, hasConnected: false), expected: .unavailable(.notPaired)),
        .init(name: "要重新確認", kind: .chat, facts: .init(link: .needsReconfirmation, hasConnected: false),
              expected: .unavailable(.needsCheck)),
        .init(name: "Bot:來源能新增", kind: .bot, facts: .init(link: .connected, hasSources: true, creation: .loaded(catalog)),
              expected: .available),
        .init(name: "群組:來源回報不能新增", kind: .botGroup, facts: .init(link: .connected, hasSources: true, creation: .loaded(catalog)),
              expected: .unavailable(.source(.featureDisabled))),
        .init(name: "Bot:沒有來源,不列", kind: .bot, facts: .init(link: .connected), expected: .absent),
        .init(name: "Bot:有來源但清單裡沒有這一種", kind: .bot,
              facts: .init(link: .connected, hasSources: true, creation: .loaded(CreationCatalog(sources: []))), expected: .absent),
        .init(name: "Bot:能新增什麼還在讀", kind: .bot, facts: .init(link: .connected, hasSources: true), expected: .reading),
        .init(name: "Bot:主機服務沒有新增能力", kind: .bot, facts: .init(link: .connected, hasSources: true, creation: .unsupported),
              expected: .unavailable(.hostServiceUpdate)),
        .init(name: "Bot:問不到能新增什麼", kind: .bot, facts: .init(link: .connected, hasSources: true, creation: .failed),
              expected: .unavailable(.source(.other))),
    ]

    @Test("一台主機對一種新增的結論", arguments: cases)
    func support(_ item: Case) {
        #expect(NewItemSupport.of(item.kind, item.facts) == item.expected)
    }
}

@Suite("新增表單:主機清單與預設")
struct NewItemHostListTests {
    static let mini = HostSelection.host(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
    static let station = HostSelection.host(UUID(uuidString: "00000000-0000-4000-8000-000000000002")!)
    static let book = HostSelection.host(UUID(uuidString: "00000000-0000-4000-8000-000000000003")!)

    static func list(_ supports: [(HostSelection, NewItemSupport)]) -> NewItemHostList {
        NewItemHostList(supports.map { (HostOption(id: $0.0, name: "主機"), $0.1) })
    }

    @Test("只列有工具的;不能選的附原因;還在讀的先不列")
    func listsOnlyHostsWithTheTool() {
        let list = Self.list([(Self.mini, .available), (Self.station, .absent), (Self.book, .unavailable(.offline))])

        #expect(list.hosts.map(\.id) == [Self.mini, Self.book])
        #expect(list.hosts.map(\.reason) == [nil, .offline])
        #expect(!list.isReading)
        #expect(Self.list([(Self.mini, .reading)]).isReading)
        #expect(Self.list([(Self.mini, .reading)]).hosts.isEmpty)
    }

    @Test("選好的那一台一直列著,就算正在重新讀取;順序不變")
    func selectedRowStays() {
        let list = Self.list([(Self.mini, .reading), (Self.station, .available), (Self.book, .absent)])

        #expect(list.rows(selected: Self.mini).map(\.id) == [Self.mini, Self.station])
        #expect(list.rows(selected: nil).map(\.id) == [Self.station])
    }

    @Test("選好之後失去工具、正在重讀:那一列寫原因,不像可以選")
    func selectedRowWithoutSupportHasAReason() {
        let list = Self.list([(Self.mini, .absent), (Self.station, .reading)])

        #expect(list.rows(selected: Self.mini).map(\.reason) == [.toolMissing])
        #expect(list.rows(selected: Self.station).map(\.reason) == [.connecting])
    }

    @Test("還在讀目前主機:欄位先列出它(連線中),能用的主機照樣可選")
    func waitingHostIsListed() {
        let list = Self.list([(Self.mini, .reading), (Self.station, .available)])

        let rows = list.rows(selected: nil, waitingFor: Self.mini)

        #expect(rows.map(\.id) == [Self.mini, Self.station])
        #expect(rows.map(\.reason) == [.connecting, nil])
    }

    struct ContentCase: CustomTestStringConvertible, Sendable {
        var name: String
        var selection: HostSelection?
        var supports: [(HostSelection, NewItemSupport)]
        var hasForm = false
        var formHasInput = false
        var isBlocked = false
        var expected: NewItemContent
        var testDescription: String { name }
    }

    nonisolated static let contents: [ContentCase] = [
        .init(name: "目前主機還在連線:主機欄位先出現,其餘骨架", selection: nil,
              supports: [(mini, .reading), (station, .available)], expected: .loading),
        .init(name: "有表單:表單", selection: mini, supports: [(mini, .available)], hasForm: true, expected: .form),
        .init(name: "不能新增、沒打字:說明", selection: mini, supports: [(mini, .unavailable(.toolNotReady(name: "herdr")))],
              hasForm: true, isBlocked: true, expected: .blocked),
        .init(name: "不能新增但打了字:留著表單", selection: mini, supports: [(mini, .unavailable(.toolNotReady(name: "herdr")))],
              hasForm: true, formHasInput: true, isBlocked: true, expected: .form),
        .init(name: "沒有能用的主機、目前主機要設定:說明", selection: nil, supports: [(mini, .absent)], isBlocked: true,
              expected: .blocked),
        .init(name: "選好了、表單還沒建好", selection: mini, supports: [(mini, .available)], expected: .loading),
        .init(name: "選好的主機正在重讀、還沒有表單:骨架", selection: mini, supports: [(mini, .reading)], expected: .loading),
        .init(name: "沒有能開表單的主機", selection: nil, supports: [(mini, .unavailable(.offline))], expected: .hostsOnly),
    ]

    @Test("第一格下面放什麼", arguments: contents)
    func content(_ item: ContentCase) {
        let content = NewItemContent.of(
            selection: item.selection, list: Self.list(item.supports), hasForm: item.hasForm, formHasInput: item.formHasInput,
            isBlocked: item.isBlocked)

        #expect(content == item.expected)
    }

    struct Case: CustomTestStringConvertible, Sendable {
        var name: String
        var supports: [(HostSelection, NewItemSupport)]
        var preferred: HostSelection
        var expected: NewItemHostList.Pick
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        .init(name: "目前主機能用:用它", supports: [(mini, .available), (station, .available)], preferred: station, expected: .host(station)),
        .init(name: "目前主機不能用:第一台能用的",
              supports: [(mini, .unavailable(.offline)), (station, .available), (book, .available)], preferred: mini,
              expected: .host(station)),
        .init(name: "目前主機沒有工具:第一台能用的", supports: [(mini, .absent), (station, .available)], preferred: mini,
              expected: .host(station)),
        .init(name: "只有一台能用:就選它", supports: [(mini, .absent), (station, .available)], preferred: book, expected: .host(station)),
        .init(name: "目前主機還在讀:等它,不先跳到別台", supports: [(mini, .reading), (station, .available)], preferred: mini,
              expected: .reading),
        .init(name: "沒有能用的、還有在讀的:等", supports: [(mini, .absent), (station, .reading)], preferred: mini, expected: .reading),
        .init(name: "讀完了都不能用:沒有", supports: [(mini, .unavailable(.offline)), (station, .absent)], preferred: mini,
              expected: .none),
    ]

    @Test("預設選哪一台", arguments: cases)
    func pick(_ item: Case) {
        #expect(Self.list(item.supports).pick(preferred: item.preferred) == item.expected)
    }
}

@MainActor
@Suite("新增表單:選好的主機與換主機")
struct NewItemPageModelTests {
    static let mini = NewItemHostListTests.mini
    static let station = NewItemHostListTests.station
    static func list(_ supports: [(HostSelection, NewItemSupport)]) -> NewItemHostList { NewItemHostListTests.list(supports) }

    static func chat() -> NewChatModel {
        NewChatModel(
            launcher: NewChatLauncher(client: HerdrClient(connection: FakeHostConnection()), folders: StubNewChatFolders()),
            folders: StubNewChatFolders())
    }

    static func source(_ kind: CreationKind) -> SourceCreationModel {
        let source = CreationSource(id: "nimbus", name: "Nimbus", offers: [CreationOffer(kind: kind)])
        return SourceCreationModel(kind: kind, source: source, connect: { preconditionFailure("不該連線") })
    }

    @Test("讀完才選;選好之後斷線、重讀都不換,打好的字還在")
    func selectionStaysThroughReconnects() {
        let page = NewItemPageModel(preselected: nil)
        page.settle(Self.list([(Self.mini, .reading)]), preferred: Self.mini)
        #expect(page.selection == nil)

        page.settle(Self.list([(Self.mini, .available), (Self.station, .available)]), preferred: Self.mini)
        let form = Self.chat()
        page.hold(chat: form, on: Self.mini)
        form.message = "整理發版說明"

        page.settle(Self.list([(Self.mini, .unavailable(.offline)), (Self.station, .available)]), preferred: Self.mini)
        page.settle(Self.list([(Self.mini, .reading)]), preferred: Self.station)

        #expect(page.selection == Self.mini)
        #expect(page.chatForm(on: Self.mini) === form)
        #expect(form.message == "整理發版說明")
    }

    @Test("開著哪一種新增,換主機、換到不能開表單的主機都不變")
    func kindStaysAcrossHosts() {
        let page = NewItemPageModel(preselected: Self.mini)
        #expect(page.heldKind == nil)
        page.hold(source: Self.source(.bot), on: Self.mini)

        _ = page.select(Self.station)

        #expect(page.heldKind == .bot)
    }

    @Test("選好的主機從清單上刪掉了:重新選")
    func removedHostIsReplaced() {
        let page = NewItemPageModel(preselected: nil)
        page.settle(Self.list([(Self.mini, .available), (Self.station, .available)]), preferred: Self.mini)

        page.settle(Self.list([(Self.station, .available)]), preferred: Self.mini)

        #expect(page.selection == Self.station)
    }

    @Test("從某個 Workspace 按新增:照舊是那一台,就算現在不能用")
    func preselectedHostWins() {
        let page = NewItemPageModel(preselected: Self.station)
        page.settle(Self.list([(Self.mini, .available), (Self.station, .unavailable(.offline))]), preferred: Self.mini)

        #expect(page.selection == Self.station)
    }

    struct GateCase: CustomTestStringConvertible, Sendable {
        var name: String
        var support: NewItemSupport
        var testDescription: String { name }
    }

    nonisolated static let gates: [GateCase] = [
        .init(name: "離線", support: .unavailable(.offline)),
        .init(name: "工具太舊", support: .unavailable(.toolTooOld(name: "herdr"))),
        .init(name: "工具沒啟動", support: .unavailable(.toolNotReady(name: "herdr"))),
        .init(name: "沒有工具了", support: .absent),
        .init(name: "重新讀取中", support: .reading),
    ]

    @Test("選到的主機不能用:聊天與來源表單都不能送;恢復就能送", arguments: gates)
    func submitFollowsTheSelectedHost(_ item: GateCase) {
        let chatPage = NewItemPageModel(preselected: Self.mini)
        let chat = Self.chat()
        chat.folder = "~/purrdr"
        chatPage.settle(Self.list([(Self.mini, item.support)]), preferred: Self.mini)
        chatPage.hold(chat: chat, on: Self.mini)
        let sourcePage = NewItemPageModel(preselected: Self.mini)
        let group = Self.source(.botGroup)
        group.name = "值班"
        group.toggleMember("docs")
        sourcePage.hold(source: group, on: Self.mini)
        sourcePage.settle(Self.list([(Self.mini, item.support)]), preferred: Self.mini)

        #expect(!chat.canStart)
        #expect(!group.canSubmit)

        chatPage.settle(Self.list([(Self.mini, .available)]), preferred: Self.mini)
        sourcePage.settle(Self.list([(Self.mini, .available)]), preferred: Self.mini)

        #expect(chat.canStart)
        #expect(group.canSubmit)
    }

    @Test("有結果不明的那一份:回來時選它那台,就算現在不能用")
    func keptFormSelectsItsHost() {
        let page = NewItemPageModel(preselected: nil)

        page.settle(
            Self.list([(Self.mini, .available), (Self.station, .unavailable(.offline))]), preferred: Self.mini, kept: [Self.station])

        #expect(page.selection == Self.station)
    }

    @Test("換主機:只保留第一則訊息,名稱類回到那台的預設")
    func switchingKeepsChatText() {
        let page = NewItemPageModel(preselected: Self.mini)
        let old = Self.chat()
        page.hold(chat: old, on: Self.mini)
        old.message = "修正登入流程"
        old.tabName = "login"
        old.workspaceName = "web"
        old.folder = "~/purrdr"

        _ = page.select(Self.station)
        let new = Self.chat()
        page.hold(chat: new, on: Self.station)

        #expect(page.selection == Self.station)
        #expect(new.message == "修正登入流程")
        #expect(new.tabName == "")
        #expect(new.workspaceName == "")
        #expect(new.folder == "")
    }

    @Test("換主機:Bot 與群組保留名字,群組成員回到預設", arguments: [CreationKind.bot, .botGroup])
    func switchingKeepsSourceName(_ kind: CreationKind) {
        let page = NewItemPageModel(preselected: Self.mini)
        let old = Self.source(kind)
        page.hold(source: old, on: Self.mini)
        old.name = "值班員"
        old.toggleMember("docs")

        let released = page.select(Self.station)
        let new = Self.source(kind)
        page.hold(source: new, on: Self.station)

        #expect(released === old)
        #expect(new.name == "值班員")
        #expect(new.members == [])
    }

    @Test("換主機:專案只保留第一則訊息,新工作區名稱回到預設")
    func switchingResetsWorkspaceName() {
        let page = NewItemPageModel(preselected: Self.mini)
        let old = Self.source(.project)
        page.hold(source: old, on: Self.mini)
        old.message = "種番茄"
        old.newWorkspaceName = "planting"

        _ = page.select(Self.station)
        let new = Self.source(.project)
        page.hold(source: new, on: Self.station)

        #expect(new.message == "種番茄")
        #expect(new.newWorkspaceName == "")
    }

    @Test("中間經過不能新增的主機,打好的字仍在")
    func textSurvivesAHostWithoutAForm() {
        let page = NewItemPageModel(preselected: Self.mini)
        let old = Self.chat()
        page.hold(chat: old, on: Self.mini)
        old.message = "先記著"

        _ = page.select(Self.station)
        _ = page.select(Self.mini)
        let new = Self.chat()
        page.hold(chat: new, on: Self.mini)

        #expect(new.message == "先記著")
    }
}

@MainActor
@Suite("新增表單:從主機回報的能力列主機")
struct NewItemHostsModelTests {
    static let mini = HostConfiguration(name: "Mac mini", hostService: HostServiceAddress("mini.tail1234.ts.net")!)
    static let station = HostConfiguration(name: "Work PC", hostService: HostServiceAddress("work.tail1234.ts.net")!)
    static var both: [HostSelection] { [.host(mini.id), .host(station.id)] }

    /// 兩台配好對的主機:第一台另外有對話來源,第二台只有聊天的工具。
    static func model() async -> HostsModel {
        await model([(mini, DemoHost(agentSource: .available)), (station, DemoHost())])
    }

    static func model(_ hosts: [(HostConfiguration, DemoHost)]) async -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = hosts.map(\.0)
        let demos = Dictionary(uniqueKeysWithValues: hosts.map { ($0.0.hostService!, $0.1) })
        let access = HostServiceAccess.ungated(
            tokens: InMemoryDeviceTokenStore(tokens: Dictionary(uniqueKeysWithValues: hosts.map { ($0.0.id, "token") })),
            pairing: HostServicePairing.untimed(http: FakeHostServiceHTTP()), deviceName: "iPhone"
        ) { address, _ in
            HTTPSHostConnection(transport: DemoHostServiceTransport(host: demos[address]!), deviceToken: { "token" })
        }
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), hostService: access, makeChannel: ChannelFactory().make)
        model.load()
        await model.agentList.load()
        await model.loadNewItemHosts()
        return model
    }

    @Test("聊天兩台都能選;Bot 只列有對應工具的那一台")
    func listsByCapability() async {
        let model = await Self.model()

        #expect(model.newItemHosts(for: .chat).hosts.map(\.id) == Self.both)
        #expect(model.newItemHosts(for: .chat).usable == Self.both)
        for kind in [NewItemKind.project, .bot, .botGroup] {
            #expect(model.newItemHosts(for: kind).hosts.map(\.id) == [.host(Self.mini.id)])
            #expect(!model.newItemHosts(for: kind).isReading)
        }
    }

    @Test("「＋」各分頁只有自己的種類,看所有主機、不看目前主機")
    func kindsPerTab() async {
        let model = await Self.model()
        // 目前主機是沒有對話來源的那一台。
        model.agentList.currentHost = .host(Self.station.id)

        #expect(model.newItemKinds(in: .chats) == [.chat, .project])
        #expect(model.newItemKinds(in: .bots) == [.bot, .botGroup])
    }

    @Test("每台主機都確定沒有聊天的工具:有別的能新增就不列「聊天」,一種都沒有時才留著說明怎麼設定")
    func chatNeedsItsTool() async {
        let other = await Self.model([(Self.mini, DemoHost(scenario: .herdrMissing, agentSource: .available))])
        #expect(other.newItemKinds(in: .chats) == [.project])

        let nothing = await Self.model([(Self.mini, DemoHost(scenario: .herdrMissing))])
        #expect(nothing.newItemKinds(in: .chats) == [.chat])
    }

    @Test("Demo 主機的群組成員與新增的 Bot、Bot 群組在 Bot 分頁,新增的專案在聊天分頁")
    func demoChatKinds() async throws {
        let model = await Self.model()
        let host = HostSelection.host(Self.mini.id)
        #expect(model.agentList.chatRows(in: .bots).map(\.title) == ["Watering rota"])

        let member = model.member(for: host)
        let source = try #require(member.creationCatalogModel()?.catalog?.sources.first)
        for kind in [CreationKind.bot, .botGroup] {
            let latest = try #require(member.creationCatalogModel()?.source(source.id))
            let form = try #require(member.sourceCreation(kind: kind, source: latest))
            await form.load()
            form.name = kind == .bot ? "Weeder" : "Night Crew"
            if kind == .botGroup {
                let first = try #require(form.bots.first)
                form.toggleMember(first.id)
            }
            _ = try #require(await form.submit())
        }
        await model.agentList.reload()

        let titles = Set(model.agentList.chatRows(in: .bots).map(\.title))
        #expect(titles == ["Watering rota", "Weeder", "Night Crew"])
        #expect(!model.agentList.chatRows(in: .chats).contains { titles.contains($0.title) })
    }
}

@Suite("新增頁要畫什麼")
struct NewItemRouteTests {
    struct Case: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var chosen: NewItemKind?
        var held: NewItemKind?
        var preselected = false
        var offered: [NewItemKind] = []
        var isReading = false
        var list = ChatListKind.chats
        var expected: NewItemRoute
    }

    @Test("「＋」選的或開著的直接進表單;只有一種不問;不只一種先問", arguments: [
        Case(testDescription: "選單選的", chosen: .project, offered: [.chat, .project], expected: .form(.project)),
        Case(testDescription: "開著的表單", held: .bot, offered: [.bot, .botGroup], list: .bots, expected: .form(.bot)),
        Case(testDescription: "在此新增聊天", preselected: true, offered: [.chat, .project], expected: .form(.chat)),
        Case(testDescription: "只有一種", offered: [.botGroup], list: .bots, expected: .form(.botGroup)),
        Case(testDescription: "兩種", offered: [.bot, .botGroup], list: .bots, expected: .chooser([.bot, .botGroup], isReading: false)),
        Case(testDescription: "聊天分頁一種都沒有:原本的設定引導", expected: .form(.chat)),
        Case(testDescription: "可能還有別種:先給選擇,不直接進唯一已知的表單", offered: [.chat], isReading: true, expected: .chooser([.chat], isReading: true)),
        Case(testDescription: "一種都還不知道:載入中", isReading: true, expected: .loading),
        Case(testDescription: "已經要問了,不用等", offered: [.chat, .project], isReading: true, expected: .chooser([.chat, .project], isReading: true)),
    ])
    func route(_ item: Case) {
        #expect(NewItemRoute.of(
            chosen: item.chosen, held: item.held, hasPreselection: item.preselected, offered: item.offered,
            isReading: item.isReading) == item.expected)
    }
}

/// 頂列「＋」按下去做什麼。
@Suite("新增:「＋」")
struct NewItemPlusActionTests {
    @Test("還在讀就不直接進唯一已知的表單;讀完只有一種才直接進", arguments: [
        ([NewItemKind.bot], false, NewItemPlusAction.form(.bot)),
        ([.bot], true, .menu([.bot], isReading: true)),
        ([.bot, .botGroup], false, .menu([.bot, .botGroup], isReading: false)),
        ([], true, .page),
        ([], false, .page),
    ])
    func action(kinds: [NewItemKind], isReading: Bool, expected: NewItemPlusAction) {
        #expect(NewItemPlusAction.of(kinds: kinds, isReading: isReading) == expected)
    }
}

@MainActor
@Suite("Bot 分頁提示:從主機回報的狀態算")
struct BotSetupModelTests {
    /// 一台配好對的主機,對話來源照 `demo`。
    static func model(_ demo: DemoHost) async -> HostsModel {
        let host = NewItemHostsModelTests.mini
        let store = MemoryHostStore()
        store.hosts = [host]
        let access = HostServiceAccess.ungated(
            tokens: InMemoryDeviceTokenStore(tokens: [host.id: "token"]),
            pairing: HostServicePairing.untimed(http: FakeHostServiceHTTP()), deviceName: "iPhone"
        ) { _, _ in
            HTTPSHostConnection(transport: DemoHostServiceTransport(host: demo), deviceToken: { "token" })
        }
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), hostService: access, makeChannel: ChannelFactory().make)
        model.load()
        await model.agentList.load()
        await model.loadNewItemHosts()
        return model
    }

    @Test("裝了沒配對:提示連接;能用:不提示")
    func promptFollowsTheHost() async throws {
        let unpaired = await Self.model(DemoHost(hasUnpairedOrca: true))
        guard case .prompt(let prompt) = unpaired.botSetup else {
            Issue.record("沒有提示:\(unpaired.botSetup)")
            return
        }
        #expect(prompt.kind == .connect(name: "Orca"))
        #expect(prompt.rows.map(\.id) == [.host(NewItemHostsModelTests.mini.id)])

        let connected = await Self.model(DemoHost(agentSource: .available))
        #expect(connected.botSetup == .none)
    }

    @Test("連接頁、安裝步驟頁與主機服務頁:各自切到設定 tab")
    func destinations() throws {
        let host = UUID()
        let tool = try #require(BotSetupTests.ades(.notInstalled).sourceTool)

        let navigation = TopNavigationModel()
        navigation.openConnections(of: host)
        #expect(navigation.pendingConnections == host)
        #expect(navigation.tab == .settings)

        navigation.openToolSetup(tool, on: .demo)
        #expect(navigation.pendingADEPage == .init(host: .demo, ade: "orca"))
    }

    /// 一台主機服務可以先連不上、之後恢復。
    final class SwitchableTransport: HostServiceTransport {
        let base: DemoHostServiceTransport
        let isOffline = Mutex(true)
        init(_ demo: DemoHost) { base = DemoHostServiceTransport(host: demo) }
        func open(bearerToken: String) async throws -> any WebSocketSession {
            if isOffline.withLock({ $0 }) { throw URLError(.cannotConnectToHost) }
            return try await base.open(bearerToken: bearerToken)
        }
    }

    static func offlineModel(_ transport: SwitchableTransport) async -> HostsModel {
        let host = NewItemHostsModelTests.mini
        let store = MemoryHostStore()
        store.hosts = [host]
        let access = HostServiceAccess.ungated(
            tokens: InMemoryDeviceTokenStore(tokens: [host.id: "token"]),
            pairing: HostServicePairing.untimed(http: FakeHostServiceHTTP()), deviceName: "iPhone"
        ) { _, _ in
            HTTPSHostConnection(transport: transport, deviceToken: { "token" })
        }
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), hostService: access, makeChannel: ChannelFactory().make)
        model.load()
        await model.agentList.load()
        await model.loadNewItemHosts()
        return model
    }

    @Test("主機恢復連線:列表先好了,工具清單當作還在讀並重讀,提示不消失")
    func promptSurvivesReconnect() async {
        let transport = SwitchableTransport(DemoHost(hasUnpairedOrca: true))
        let model = await Self.offlineModel(transport)

        transport.isOffline.withLock { $0 = false }
        await model.agentList.load()

        await model.member(for: .host(NewItemHostsModelTests.mini.id)).toolReread?.value
        guard case .prompt(let prompt) = model.botSetup else {
            Issue.record("沒有提示:\(model.botSetup)")
            return
        }
        #expect(prompt.kind == .connect(name: "Orca"))
    }

    @Test("從沒連上過的離線主機:「＋」不因它多出種類,聊天一律在;表單仍列出它並寫離線")
    func neverConnectedHostAddsNoKinds() async {
        let model = await Self.offlineModel(SwitchableTransport(DemoHost()))

        #expect(model.newItemKinds(in: .chats) == [.chat])
        #expect(model.newItemKinds(in: .bots) == [])
        #expect(!model.isReadingNewItemKinds(in: .bots))
        #expect(model.newItemHosts(for: .bot).hosts.map(\.reason) == [.offline])
    }
}
