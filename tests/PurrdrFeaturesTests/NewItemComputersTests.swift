import Foundation
import PurrdrAgentFeatures
import PurrdrCore
@testable import PurrdrFeatures
import PurrdrDemo
import PurrdrHTTPS
import PurrdrSSH
import PurrdrTestSupport
import Testing

/// 新增表單的第一格:哪些電腦能新增這一種、能不能選、原因(#1741)。來源用虛構名稱:只看主機回報的能力,不認工具名稱。
@Suite("新增表單:哪些電腦能新增")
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
        var facts: NewItemComputerFacts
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

    @Test("一台電腦對一種新增的結論", arguments: cases)
    func support(_ item: Case) {
        #expect(NewItemSupport.of(item.kind, item.facts) == item.expected)
    }
}

@Suite("新增表單:電腦清單與預設")
struct NewItemComputerListTests {
    static let mini = HostSelection.host(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
    static let station = HostSelection.host(UUID(uuidString: "00000000-0000-4000-8000-000000000002")!)
    static let book = HostSelection.host(UUID(uuidString: "00000000-0000-4000-8000-000000000003")!)

    static func list(_ supports: [(HostSelection, NewItemSupport)]) -> NewItemComputerList {
        NewItemComputerList(supports.map { (HostOption(id: $0.0, name: "電腦"), $0.1) })
    }

    @Test("只列有工具的;不能選的附原因;還在讀的先不列")
    func listsOnlyHostsWithTheTool() {
        let list = Self.list([(Self.mini, .available), (Self.station, .absent), (Self.book, .unavailable(.offline))])

        #expect(list.computers.map(\.id) == [Self.mini, Self.book])
        #expect(list.computers.map(\.reason) == [nil, .offline])
        #expect(!list.isReading)
        #expect(Self.list([(Self.mini, .reading)]).isReading)
        #expect(Self.list([(Self.mini, .reading)]).computers.isEmpty)
    }

    @Test("選好的那一台一直列著,就算正在重新讀取;順序不變")
    func selectedRowStays() {
        let list = Self.list([(Self.mini, .reading), (Self.station, .available), (Self.book, .absent)])

        #expect(list.rows(selected: Self.mini).map(\.id) == [Self.mini, Self.station])
        #expect(list.rows(selected: nil).map(\.id) == [Self.station])
    }

    struct Case: CustomTestStringConvertible, Sendable {
        var name: String
        var supports: [(HostSelection, NewItemSupport)]
        var preferred: HostSelection
        var expected: NewItemComputerList.Pick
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
@Suite("新增表單:選好的電腦與換電腦")
struct NewItemPageModelTests {
    static let mini = NewItemComputerListTests.mini
    static let station = NewItemComputerListTests.station
    static func list(_ supports: [(HostSelection, NewItemSupport)]) -> NewItemComputerList { NewItemComputerListTests.list(supports) }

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

    @Test("開著哪一種新增,換電腦、換到不能開表單的電腦都不變")
    func kindStaysAcrossHosts() {
        let page = NewItemPageModel(preselected: Self.mini)
        #expect(page.heldKind == nil)
        page.hold(source: Self.source(.bot), on: Self.mini)

        _ = page.select(Self.station)

        #expect(page.heldKind == .bot)
    }

    @Test("選好的電腦從清單上刪掉了:重新選")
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

    @Test("換電腦:聊天保留第一則訊息與自己打的名稱,其餘回到那台的預設")
    func switchingKeepsChatText() {
        let page = NewItemPageModel(preselected: Self.mini)
        let old = Self.chat()
        page.hold(chat: old, on: Self.mini)
        old.message = "修正登入流程"
        old.tabName = "login"
        old.folder = "~/purrdr"

        _ = page.select(Self.station)
        let new = Self.chat()
        page.hold(chat: new, on: Self.station)

        #expect(page.selection == Self.station)
        #expect(new.message == "修正登入流程")
        #expect(new.tabName == "login")
        #expect(new.folder == "")
    }

    @Test("換電腦:Bot 與群組保留名字,群組成員回到預設", arguments: [CreationKind.bot, .botGroup])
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

    @Test("中間經過不能新增的電腦,打好的字仍在")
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
@Suite("新增表單:從主機回報的能力列電腦")
struct NewItemHostsModelTests {
    static let mini = HostConfiguration(name: "Mac mini", hostService: HostServiceAddress("mini.tail1234.ts.net")!)
    static let station = HostConfiguration(name: "Work PC", hostService: HostServiceAddress("work.tail1234.ts.net")!)
    static var both: [HostSelection] { [.host(mini.id), .host(station.id)] }

    /// 兩台配好對的主機:第一台另外有對話來源,第二台只有聊天的工具。
    static func model() async -> HostsModel {
        let store = MemoryHostStore()
        store.hosts = [mini, station]
        let demos = [mini.hostService!: DemoHost(agentSource: .available), station.hostService!: DemoHost()]
        let access = HostServiceAccess.ungated(
            tokens: InMemoryDeviceTokenStore(tokens: [mini.id: "token", station.id: "token"]),
            pairing: HostServicePairing.untimed(http: FakeHostServiceHTTP()), deviceName: "iPhone"
        ) { address, _ in
            HTTPSHostConnection(transport: DemoHostServiceTransport(host: demos[address]!), deviceToken: { "token" })
        }
        let model = HostsModel(store: store, demoChannel: InertHostChannel(), hostService: access, makeChannel: ChannelFactory().make)
        model.load()
        await model.agentList.load()
        await model.loadNewItemComputers()
        return model
    }

    @Test("聊天兩台都能選;Bot 只列有對應工具的那一台")
    func listsByCapability() async {
        let model = await Self.model()

        #expect(model.newItemComputers(for: .chat).computers.map(\.id) == Self.both)
        #expect(model.newItemComputers(for: .chat).usable == Self.both)
        for kind in [NewItemKind.project, .bot, .botGroup] {
            #expect(model.newItemComputers(for: kind).computers.map(\.id) == [.host(Self.mini.id)])
            #expect(!model.newItemComputers(for: kind).isReading)
        }
    }
}
