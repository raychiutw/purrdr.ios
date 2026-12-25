import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// 協助準備 herdr(#1580):引導與主機頁共用的每台主機一份。
@MainActor
@Suite("協助準備 herdr")
struct HerdrSetupModelTests {
    struct GuideCase: Sendable, CustomTestStringConvertible {
        let name: String
        var reason: HerdrUnreadiness = .notInstalled
        var canSetUp = true
        var readOnly = false
        var activity: HerdrSetupActivity = .idle
        let expected: HerdrSetupGuide
        var testDescription: String { name }
    }

    nonisolated static let guides: [GuideCase] = [
        GuideCase(name: "沒裝", expected: .offer(.install)),
        GuideCase(name: "沒啟動", reason: .notRunning, expected: .offer(.start)),
        GuideCase(name: "判斷不了:按了主機也不會裝,只給指令", reason: .undetermined, expected: .manual(.undetermined)),
        GuideCase(name: "舊主機", canSetUp: false, expected: .manual(.hostServiceOutdated)),
        GuideCase(name: "舊主機加唯讀:以更新主機服務為準", canSetUp: false, readOnly: true, expected: .manual(.hostServiceOutdated)),
        GuideCase(name: "唯讀沒裝", readOnly: true, expected: .manual(.readOnly)),
        GuideCase(name: "唯讀沒啟動", reason: .notRunning, readOnly: true, expected: .manual(.readOnly)),
        GuideCase(name: "安裝中", activity: .installing, expected: .working(.install)),
        GuideCase(name: "啟動中", reason: .notRunning, activity: .starting, expected: .working(.start)),
        GuideCase(name: "唯讀也看得到別台裝置觸發的進度", readOnly: true, activity: .installing, expected: .working(.install)),
        GuideCase(
            name: "失敗可重試", activity: .failed(.network, detail: "curl: (6)"),
            expected: .failed(.network, detail: "curl: (6)", canRetry: true)),
        GuideCase(
            name: "失敗、唯讀:不能重試", readOnly: true, activity: .failed(.permission, detail: nil),
            expected: .failed(.permission, detail: nil, canRetry: false)),
    ]

    @Test("狀態 × 主機支援 × 唯讀 → 按鈕與指令", arguments: guides)
    func guide(_ testCase: GuideCase) {
        let support = HerdrSetupSupport(system: .linux, canSetUp: testCase.canSetUp, isReadOnly: testCase.readOnly)
        #expect(HerdrSetupGuide.resolve(testCase.reason, support: support, activity: testCase.activity) == testCase.expected)
    }

    struct CommandCase: Sendable, CustomTestStringConvertible {
        let system: HostOperatingSystem
        let reason: HerdrUnreadiness
        let expected: [String?]
        var testDescription: String { "\(system)／\(reason)" }
    }

    nonisolated static let unixInstall = "curl -fsSL https://herdr.dev/install.sh | sh"
    nonisolated static let windowsInstall = #"powershell -ExecutionPolicy Bypass -c "irm https://herdr.dev/install.ps1 | iex""#

    @Test("指令依作業系統與狀態", arguments: [
        CommandCase(system: .macOS, reason: .notInstalled, expected: [unixInstall, nil, "herdr"]),
        CommandCase(system: .linux, reason: .notInstalled, expected: [unixInstall, nil, "herdr"]),
        CommandCase(system: .windows, reason: .notInstalled, expected: [windowsInstall, nil, "herdr"]),
        CommandCase(system: .macOS, reason: .notRunning, expected: ["herdr"]),
        CommandCase(system: .windows, reason: .notRunning, expected: ["herdr"]),
        CommandCase(system: .linux, reason: .undetermined, expected: [unixInstall, nil, "herdr"]),
    ])
    func commands(_ testCase: CommandCase) {
        #expect(HerdrSetupCommand.commands(for: testCase.reason, system: testCase.system).map(\.text) == testCase.expected)
    }

    private func model(
        _ host: FakeHerdrSetupHost, savedSystem: HostOperatingSystem? = nil, agents: Set<AgentID>? = [.claude],
        sleeper: RecordingSleeper = RecordingSleeper()
    ) -> HerdrSetupModel {
        HerdrSetupModel(
            host: host, savedSystem: savedSystem, installedAgents: { agents }, sleep: sleeper.sleep)
    }

    private static func report(_ reason: HerdrUnreadiness, _ activity: HerdrSetupActivity = .idle) -> HerdrSetupReport {
        HerdrSetupReport(.notReady(reason, activity))
    }

    @Test("讀到狀態只顯示按鈕,不自己執行")
    func refreshDoesNotStart() async {
        let host = FakeHerdrSetupHost()
        let model = model(host)
        #expect(model.status == .checking)

        await model.refresh()

        #expect(model.status == .notReady(.notInstalled, .offer(.install)))
        #expect(!model.showsCommands)
        #expect(model.commands.isEmpty)
        #expect(await host.calls == [.status])
    }

    @Test("按下後立刻顯示進行中;輪詢到就緒,自動繼續一次")
    func setUpThenPollUntilReady() async {
        let host = FakeHerdrSetupHost(
            statuses: [
                Self.report(.notInstalled), Self.report(.notInstalled, .installing), Self.report(.notRunning, .starting),
                HerdrSetupReport(.ready),
            ])
        let sleeper = RecordingSleeper(fires: { _ in true })
        let model = model(host, sleeper: sleeper)
        var continued = 0
        model.onReady = { continued += 1 }
        await model.refresh()

        await model.setUp()
        #expect(model.status == .notReady(.notInstalled, .working(.install)))
        await model.run()

        #expect(model.status == .ready(suggestsAgent: false))
        #expect(continued == 1)
        #expect(await sleeper.requested == [HerdrSetupModel.workingInterval, HerdrSetupModel.workingInterval])
        await model.refresh()
        #expect(continued == 1, "已就緒再讀一次不重複繼續")
    }

    @Test("使用者自己裝好:沒按任何東西也會自動繼續")
    func selfInstallContinues() async {
        let host = FakeHerdrSetupHost(statuses: [Self.report(.notInstalled), HerdrSetupReport(.ready)])
        let sleeper = RecordingSleeper(fires: { _ in true })
        let model = model(host, sleeper: sleeper)
        var continued = 0
        model.onReady = { continued += 1 }

        await model.run()

        #expect(continued == 1)
        #expect(await sleeper.requested == [HerdrSetupModel.idleInterval])
        #expect(await host.calls == [.status, .status])
    }

    @Test("就緒但主機沒有任何 Agent:建議下一步;讀不到清單不打擾", arguments: [
        (Set<AgentID>(), true), (Set<AgentID>([.codex]), false),
    ])
    func suggestsAgent(agents: Set<AgentID>, expected: Bool) async {
        let host = FakeHerdrSetupHost(statuses: [HerdrSetupReport(.ready)])
        let model = model(host, agents: agents)

        await model.refresh()

        #expect(model.status == .ready(suggestsAgent: expected))
    }

    @Test("讀不到 Agent 清單:不建議")
    func agentsUnknown() async {
        let model = model(FakeHerdrSetupHost(statuses: [HerdrSetupReport(.ready)]), agents: nil)
        await model.refresh()
        #expect(model.status == .ready(suggestsAgent: false))
    }

    @Test("失敗:原因、原始輸出與指令;再試一次重新執行")
    func failureAndRetry() async {
        let host = FakeHerdrSetupHost(
            support: .init(system: .windows, canSetUp: true, isReadOnly: false),
            start: Self.report(.notInstalled, .failed(.network, detail: "irm: timeout")))
        let model = model(host)
        await model.refresh()

        await model.setUp()

        #expect(model.status == .notReady(.notInstalled, .failed(.network, detail: "irm: timeout", canRetry: true)))
        #expect(model.commands.map(\.text) == [Self.windowsInstall, nil, "herdr"])
        await host.setStart(.success(Self.report(.notInstalled, .installing)))
        await model.setUp()
        #expect(model.status == .notReady(.notInstalled, .working(.install)))
        #expect(await host.calls == [.status, .start, .start])
    }

    @Test("進行中再按不重送")
    func secondPressIsIgnored() async {
        let host = FakeHerdrSetupHost()
        let model = model(host)
        await model.refresh()
        await model.setUp()

        await model.setUp()

        #expect(await host.calls == [.status, .start])
    }

    @Test("按下之前發出、之後才回來的狀態丟掉,不把進行中改回按鈕")
    func staleReadIsDropped() async throws {
        let host = FakeHerdrSetupHost()
        let model = model(host)
        await model.refresh()
        await host.hold(.status)
        let stale = Task { await model.refresh() }
        try await pollWhile { await !host.isHolding }

        await model.setUp()
        await host.releaseHeld()
        await stale.value

        #expect(model.status == .notReady(.notInstalled, .working(.install)))
    }

    @Test("送出中讀到的閒置狀態也丟掉")
    func readWhileRequestingIsDropped() async throws {
        let host = FakeHerdrSetupHost()
        let model = model(host)
        await model.refresh()
        await host.hold(.start)
        let pressed = Task { await model.setUp() }
        try await pollWhile { await !host.isHolding }

        await model.refresh()

        #expect(model.status == .notReady(.notInstalled, .working(.install)))
        await host.releaseHeld()
        await pressed.value
    }

    @Test("送不出去:按鈕回來,說明原因")
    func requestFails() async {
        let host = FakeHerdrSetupHost()
        await host.setStart(.failure(HostServiceError.connectionLost))
        let model = model(host)
        await model.refresh()

        await model.setUp()

        #expect(model.status == .notReady(.notInstalled, .offer(.install)))
        #expect(model.error != nil)
        await model.refresh()
        #expect(model.error == nil)
    }

    @Test("主機回唯讀或主機服務太舊:改成只給指令", arguments: [
        (HostServiceError.readOnlyDevice, HerdrSetupManualReason.readOnly),
        (.hostServiceUpdateRequired(.herdrSetup, installedVersion: "0.29.1"), .hostServiceOutdated),
    ])
    func rejectionBecomesManual(error: HostServiceError, reason: HerdrSetupManualReason) async {
        let host = FakeHerdrSetupHost()
        await host.setStart(.failure(error))
        let model = model(host)
        await model.refresh()

        await model.setUp()

        #expect(model.status == .notReady(.notInstalled, .manual(reason)))
        #expect(!model.commands.isEmpty)
    }

    @Test("主機沒回報作業系統:用存著的;都沒有就請使用者選")
    func systemChoice() async {
        let support = HerdrSetupSupport(system: nil, canSetUp: false, isReadOnly: false)
        let saved = model(FakeHerdrSetupHost(support: support), savedSystem: .linux)
        await saved.refresh()
        #expect(!saved.needsSystemChoice)
        #expect(saved.commands.first?.text == Self.unixInstall)

        let unknown = model(FakeHerdrSetupHost(support: support))
        await unknown.refresh()
        #expect(unknown.needsSystemChoice)
        #expect(unknown.commands.isEmpty)
        unknown.chosenSystem = .windows
        #expect(unknown.commands.first?.text == Self.windowsInstall)
        #expect(unknown.needsSystemChoice, "自己選的可以再改")
    }

    @Test("狀態讀不到:留著上次的狀態並說明;不認得的值回報一次")
    func readFailureAndUnknownValues() async {
        let host = FakeHerdrSetupHost()
        var reported: [Set<InterpretationKind>] = []
        let model = HerdrSetupModel(host: host, installedAgents: { [.claude] }, reportUnknown: { reported.append($0) })
        await host.setStatuses([
            .success(HerdrSetupReport(.notReady(.undetermined, .idle), hasUnrecognizedValue: true)),
            .failure(HostServiceError.connectionLost),
        ])

        await model.refresh()
        await model.refresh()

        #expect(model.status == .notReady(.undetermined, .manual(.undetermined)))
        #expect(model.error != nil)
        #expect(reported == [[.herdrSetup]])
    }
}
