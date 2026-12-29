import PurrdrCore
import Testing

/// 主機裝了哪些工具(#1716)。名稱一律虛構:結果只看識別碼推出的設定方式與狀態。
@Suite("主機的工具清單")
struct HostADEsTests {
    static func ade(_ id: String, _ state: ADEStatus.State, name: String? = nil) -> ADEStatus {
        ADEStatus(id: id, name: name ?? (id == "herdr" ? "Nimbus" : "Cumulus"), state: state)
    }

    /// 虛構的工具:能力直接給(主機之後回報能力時走這條)。
    static func fictional(_ id: String, _ state: ADEStatus.State, purrdr: Bool) -> HostADEs.Tool {
        HostADEs.Tool(
            status: ADEStatus(id: id, name: id.capitalized, state: state),
            setup: purrdr
                ? .byPurrdr(command: id)
                : .byLink(installPage: "https://example.com/\(id)", pairProgram: id, linuxPairProgram: "\(id)-ide", connectCommand: "purrdr \(id) connect"))
    }

    /// 兩套輸入:真實識別碼推出能力,與虛構識別碼直接給能力。結果要一樣。
    static func lists(managed: ADEStatus.State, linked: ADEStatus.State) -> [HostADEs] {
        [
            HostADEs(reported: [ade("herdr", managed), ade("orca", linked)], link: .init()),
            HostADEs(tools: [fictional("nimbus", managed, purrdr: true), fictional("cumulus", linked, purrdr: false)]),
        ]
    }

    enum Next: Equatable { case none, setUpManaged, setUpLinked, choose(Int) }

    static func kind(_ next: HostADEs.NextStep) -> Next {
        switch next {
        case .none: return .none
        case .setUp(let tool): if case .byPurrdr = tool.setup { return .setUpManaged } else { return .setUpLinked }
        case .choose(let tools): return .choose(tools.count)
        }
    }

    enum Chat: Equatable { case available, onHost, setUp }

    static func kind(_ chat: HostADEs.NewChat) -> Chat {
        switch chat {
        case .available: .available
        case .onHost: .onHost
        case .setUp: .setUp
        }
    }

    struct Case: Sendable {
        var managed: ADEStatus.State
        var linked: ADEStatus.State
        var usable: Bool
        var next: Next
        var chat: Chat
    }

    static let cases = [
        // 兩個都有、只有 herdr
        Case(managed: .available, linked: .available, usable: true, next: .none, chat: .available),
        Case(managed: .available, linked: .notInstalled, usable: true, next: .none, chat: .available),
        // 只有 Orca
        Case(managed: .notInstalled, linked: .available, usable: true, next: .none, chat: .onHost),
        // Orca 還沒連接
        Case(managed: .notInstalled, linked: .notPaired, usable: false, next: .setUpLinked, chat: .setUp),
        // 都沒有
        Case(managed: .notInstalled, linked: .notInstalled, usable: false, next: .choose(2), chat: .setUp),
        // herdr 裝了沒啟動
        Case(managed: .notRunning, linked: .notInstalled, usable: false, next: .setUpManaged, chat: .setUp),
        Case(managed: .unknown, linked: .notInstalled, usable: false, next: .setUpManaged, chat: .setUp),
        Case(managed: .notRunning, linked: .notPaired, usable: false, next: .choose(2), chat: .setUp),
    ]

    @Test("有沒有能用的、下一步、能不能新增聊天", arguments: cases)
    func answers(_ expected: Case) {
        for ades in Self.lists(managed: expected.managed, linked: expected.linked) {
            #expect(ades.hasUsableTool == expected.usable)
            #expect(Self.kind(ades.nextStep) == expected.next)
            #expect(Self.kind(ades.newChat) == expected.chat)
        }
    }

    @Test("依識別碼推出怎麼設定;認不得的不猜")
    func derivedSetup() {
        let ades = HostADEs(reported: [Self.ade("herdr", .available), Self.ade("orca", .available), Self.ade("Orca", .available)], link: .init())
        #expect(ades.tools.map(\.setup) == [
            .byPurrdr(command: "herdr"),
            .byLink(
                installPage: "https://github.com/stablyai/orca/releases/latest", pairProgram: "orca", linuxPairProgram: "orca-ide",
                connectCommand: "purrdr orca connect"),
            .unknown,
        ])
    }

    @Test("沒回報工具清單:照連線狀態推出 herdr 與主機給的來源", arguments: [
        (HerdrUnreadiness?.none, ADEStatus.State.available), (.notInstalled, .notInstalled), (.notRunning, .notRunning), (.undetermined, .unknown),
    ])
    func derivedFromLink(_ unreadiness: HerdrUnreadiness?, _ state: ADEStatus.State) {
        let ades = HostADEs(
            reported: nil,
            link: .init(herdrUnreadiness: unreadiness, sources: [.init(id: "cumulus", name: "Cumulus", state: .notRunning)]))
        #expect(ades.tools.map(\.status.state) == [state, .notRunning])
        #expect(ades.tools.map(\.name) == ["herdr", "Cumulus"])
        #expect(ades.purrdrManaged?.id == "herdr")
    }

    @Test("連線上看到的比查到的新:herdr 沒好、來源可用都以連線為準")
    func linkOverridesStaleReport() {
        let ades = HostADEs(
            reported: [Self.ade("herdr", .available), Self.ade("orca", .notPaired)],
            link: .init(herdrUnreadiness: .notRunning, sources: [.init(id: "orca", name: "Cumulus", state: .available)]))
        #expect(ades.tools.map(\.status.state) == [.notRunning, .available])
    }

    @Test("虛構名稱也走連線合併與太舊判斷:代管的工具看連線狀態與版本,另一個看來源")
    func fictionalLinkMerge() {
        let ades = HostADEs(
            reported: [Self.ade("nimbus", .available), Self.ade("cumulus", .notPaired)],
            link: .init(herdrVersion: "0.9.0", sources: [.init(id: "cumulus", name: "Cumulus", state: .available)]),
            setup: { Self.fictional($0, .available, purrdr: $0 == "nimbus").setup })
        #expect(ades.tools.map(\.status.state) == [.available, .available])
        #expect(ades.tools.map(\.needsUpdate) == [true, false])
        #expect(ades.newChat == .onHost(ades.tools.filter(\.isUsable)))
    }

    @Test("虛構名稱:代管的工具沒啟動以連線為準")
    func fictionalLinkState() {
        let ades = HostADEs(
            reported: [Self.ade("nimbus", .available)], link: .init(herdrUnreadiness: .notRunning),
            setup: { Self.fictional($0, .available, purrdr: true).setup })
        #expect(ades.tools.map(\.status.state) == [.notRunning])
    }

    @Test("herdr 太舊:不能用、要更新;有別的能用就不擋", arguments: [("0.9.0", true), ("0.9.5", false), ("", false)])
    func tooOld(_ version: String, _ isOld: Bool) {
        let ades = HostADEs(reported: nil, link: .init(herdrVersion: version))
        #expect(ades.purrdrManaged?.needsUpdate == isOld)
        #expect(ades.hasUsableTool == !isOld)
    }
}
