import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// Ultracode 開關(purrdr.ios#1448、ADR-0037):目前狀態只讀主機 `agent.controls` 的 `ultracode`,
/// 切換走 `agent.controls.switch`;**不讀畫面、不比對 Agent 文字**。
@Suite("Ultracode 顯示規則")
struct UltracodeControlsTests {
    private static func controls(
        _ ultracode: ReportedControl?, unadvertised: Bool = false, link: AgentControls.Link = .init(), switchOutdated: Bool = false
    ) -> AgentControls {
        AgentControls(
            reported: .claude(ultracode: ultracode), switchNeedsHostUpdate: switchOutdated, ultracodeUnadvertised: unadvertised, link: link)
    }

    @Test("主機回報決定顯示:known 依值、unknown 顯示但停用、unsupported 與沒有這欄都不顯示")
    func visibilityFromHost() {
        #expect(Self.controls(.value("on")).ultracode == .on)
        #expect(Self.controls(.value("off")).ultracode == .off)
        #expect(Self.controls(.value(nil)).ultracode == .unknown)
        #expect(Self.controls(ReportedControl(state: .unsupported)).ultracode == nil)
        #expect(Self.controls(nil).ultracode == nil)
        // 看不懂的值不猜。
        #expect(Self.controls(.value("maybe")).ultracode == .unknown)
    }

    @Test("主機明確沒宣告 agent_controls_ultracode:即使有這欄也不顯示")
    func unadvertisedHidden() {
        #expect(Self.controls(.value("on"), unadvertised: true).ultracode == nil)
        #expect(Self.controls(.value("on"), unadvertised: true).ultracodeLock == nil)
    }

    @Test("停用原因表:主機太舊 > 唯讀 > 離線 > 等你回覆 > 工作中 > 讀不出;其他可切換")
    func lockTable() {
        func lock(_ link: AgentControls.Link, value: ReportedControl = .value("off"), outdated: Bool = false) -> AgentControls.UltracodeLock? {
            Self.controls(value, link: link, switchOutdated: outdated).ultracodeLock
        }
        #expect(lock(.init(), outdated: true) == .hostServiceOutdated)
        #expect(lock(.init(isReadOnly: true, isOffline: true)) == .readOnlyDevice)
        #expect(lock(.init(isOffline: true, agentStatus: .blocked)) == .offline)
        #expect(lock(.init(agentStatus: .blocked)) == .waitingForYou)
        #expect(lock(.init(agentStatus: .working)) == .working)
        #expect(lock(.init(agentStatus: .idle), value: .value(nil)) == .unreadable)
        #expect(lock(.init(agentStatus: .idle)) == nil)
    }

    @Test("主機回報 unknown 會算進 unknownControls,所以經 UnknownInterpretation 記診斷")
    func unknownIsReported() {
        let reported = ReportedAgentControls.claude(ultracode: .value(nil))
        #expect(reported.unknownControls == ["ultracode"])
        #expect(UnknownInterpretation.kinds(in: reported) == [.agentControls])
        #expect(ReportedAgentControls.claude(ultracode: .value("on")).unknownControls.isEmpty)
        #expect(ReportedAgentControls.claude(ultracode: ReportedControl(state: .unsupported)).unknownControls.isEmpty)
    }
}

/// 共用案例 `agent-controls-ultracode-cases.json`:主機對每個情境回的 `ultracode`,app 逐案對到顯示狀態。
/// 預期依案例檔裡真實錄製的情境手寫成表(state/value → 顯示),不是把輸出再套回輸入。
@Suite("共用案例:agent.controls 的 ultracode")
struct UltracodeSharedCasesTests {
    static let expectedDisplay: [String: AgentControls.UltracodeState?] = [
        "known/on": .on, "known/off": .off, "unknown/-": .unknown, "unsupported/-": nil,
    ]

    private static func cases() throws -> [(name: String, state: String, value: String?)] {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "vendor/purrdr-host/protocol/agent-controls-ultracode-cases.json")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(root["cases"] as? [[String: Any]])
        return try cases.map { item in
            let expect = try #require(item["expect"] as? [String: Any])
            let ultracode = try #require(expect["ultracode"] as? [String: Any])
            return (item["name"] as? String ?? "", try #require(ultracode["state"] as? String), ultracode["value"] as? String)
        }
    }

    @Test("每個案例的 state/value 組合都在 app 認得的表裡")
    func everyShapeIsKnown() throws {
        let shapes = Set(try Self.cases().map { "\($0.state)/\($0.value ?? "-")" })
        #expect(!shapes.isEmpty)
        #expect(shapes.isSubset(of: Set(Self.expectedDisplay.keys)))
    }

    @Test("逐案轉成型別化的值再對到顯示狀態,與手寫預期一致")
    func casesMapToDisplay() throws {
        for item in try Self.cases() {
            let wire = HostServiceProtocol.AgentControlValue(state: item.state, value: item.value)
            let controls = AgentControls(reported: .claude(ultracode: ReportedControl(wire)))
            let expected = try #require(Self.expectedDisplay["\(item.state)/\(item.value ?? "-")"], Comment(rawValue: item.name))
            #expect(controls.ultracode == expected, Comment(rawValue: item.name))
        }
    }
}

@MainActor
@Suite("Ultracode 切換(聊天 model)")
struct ConversationUltracodeTests {
    typealias Result = AgentControlSwitchResult

    private static func opened(
        _ ultracode: ReportedControl?, advertises: Bool? = nil
    ) async throws -> (setup: ConversationSetup.Setup, host: RoutingHost) {
        let (setup, host) = try await ConversationPermissionModeTests.opened(reported: .claude(ultracode: ultracode))
        if let advertises {
            await host.setAdvertisesUltracode(advertises)
            await setup.model.refreshControls()
        }
        return (setup, host)
    }

    @Test("known off 開啟:請求帶 ultracode 與 on,結果內嵌的狀態生效,不讀畫面、不送按鍵")
    func switchOn() async throws {
        let (setup, host) = try await Self.opened(.value("off"))
        #expect(setup.model.ultracodeIsOn == false)
        await host.setAgentControlsSwitch(.result(.result(.ultracode, requested: "on", .switched, controls: .claude(ultracode: .value("on")))))

        await setup.model.setUltracode(true)

        let calls = await host.agentControlSwitches
        #expect(calls.map(\.control) == [.ultracode] && calls.map(\.value) == ["on"])
        #expect(calls.first?.session == ConversationModelTests.sessionID)
        #expect(setup.model.ultracodeIsOn == true)
        #expect(setup.model.controlSwitchFailure == nil)
        #expect(await ConversationSetup.paneReads(setup) == 0)
        #expect(await ConversationSetup.keyRequests(setup).isEmpty)
    }

    @Test("on 關閉:送 off")
    func switchOff() async throws {
        let (setup, host) = try await Self.opened(.value("on"))
        await host.setAgentControlsSwitch(.result(.result(.ultracode, requested: "off", .switched, controls: .claude(ultracode: .value("off")))))

        await setup.model.setUltracode(false)

        #expect(await host.agentControlSwitches.map(\.value) == ["off"])
        #expect(setup.model.ultracodeIsOn == false)
    }

    @Test("主機回 unsupported / value_not_offered:顯示白話原因,狀態不變,不給再試")
    func notOffered() async throws {
        let (setup, host) = try await Self.opened(.value("off"))
        await host.setAgentControlsSwitch(.result(.result(.ultracode, requested: "on", .unsupported, reason: .valueNotOffered, controls: .claude(ultracode: .value("off")))))

        await setup.model.setUltracode(true)

        let failure = try #require(setup.model.controlSwitchFailure)
        #expect(failure.control == .ultracode && failure.kind == .valueNotOffered && !failure.canRetry)
        #expect(setup.model.ultracodeIsOn == false)
        #expect(setup.haptics.played.contains(.error))
    }

    @Test("unknown:顯示但停用,切換不送任何請求")
    func unknownIsDisabled() async throws {
        let (setup, host) = try await Self.opened(.value(nil))
        #expect(setup.model.controls.ultracode == .unknown)
        #expect(setup.model.controls.ultracodeLock == .unreadable)

        await setup.model.setUltracode(true)

        #expect(await host.agentControlSwitches.isEmpty)
    }

    @Test("不支援(unsupported)與沒有這欄:不顯示")
    func hidden() async throws {
        let (unsupported, _) = try await Self.opened(ReportedControl(state: .unsupported))
        #expect(unsupported.model.controls.ultracode == nil && unsupported.model.ultracodeIsOn == nil)
        let (missing, _) = try await Self.opened(nil)
        #expect(missing.model.controls.ultracode == nil)
    }

    @Test("主機明確沒宣告能力:不顯示;不知道(nil)時不擋")
    func advertisement() async throws {
        let (no, _) = try await Self.opened(.value("on"), advertises: false)
        #expect(no.model.controlsLackUltracode && no.model.controls.ultracode == nil)
        let (yes, _) = try await Self.opened(.value("on"), advertises: true)
        #expect(!yes.model.controlsLackUltracode && yes.model.controls.ultracode == .on)
        let (unknown, _) = try await Self.opened(.value("on"))
        #expect(!unknown.model.controlsLackUltracode && unknown.model.controls.ultracode == .on)
    }
}

/// 三個控制項(權限模式、模型、Ultracode)共用同一份停用原因(`AgentControls.ControlLock`):
/// 共同條件對三者一致;各自只多自己特有的原因。
@Suite("控制項停用原因共用")
struct SharedControlLockTests {
    struct Row: Sendable, CustomTestStringConvertible {
        var name: String
        var link: AgentControls.Link
        var outdated = false
        var permission: AgentControls.ControlLock?
        var model: AgentControls.ControlLock?
        var ultracode: AgentControls.ControlLock?
        var testDescription: String { name }
    }

    nonisolated static let rows: [Row] = [
        Row(name: "主機太舊", link: .init(), outdated: true, permission: .hostServiceOutdated, model: .hostServiceOutdated, ultracode: .hostServiceOutdated),
        Row(name: "唯讀", link: .init(isReadOnly: true), permission: .readOnlyDevice, model: .readOnlyDevice, ultracode: .readOnlyDevice),
        Row(name: "離線", link: .init(isOffline: true), permission: .offline, model: .offline, ultracode: .offline),
        Row(name: "等你回覆", link: .init(agentStatus: .blocked), permission: .waitingForYou, model: .waitingForYou, ultracode: .waitingForYou),
        // 畫面有提問時切換會把按鍵送進提問,所以三個控制項(含權限模式)都停用。
        Row(name: "有提問在等", link: .init(hasPrompt: true, agentStatus: .idle), permission: .waitingForYou, model: .waitingForYou, ultracode: .waitingForYou),
        // 工作中:權限模式不預先停用(由主機回 busy),其他兩者停用。
        Row(name: "工作中", link: .init(agentStatus: .working), permission: nil, model: .working, ultracode: .working),
        Row(name: "閒置", link: .init(agentStatus: .idle), permission: nil, model: nil, ultracode: nil),
    ]

    @Test("共同條件對三個控制項一致", arguments: rows)
    func commonConditions(_ row: Row) {
        let controls = AgentControls(
            reported: .claude(ultracode: .value("off")), switchNeedsHostUpdate: row.outdated, link: row.link)
        #expect(controls.permissionModeLock == row.permission)
        #expect(controls.modelChoiceLock == row.model)
        #expect(controls.ultracodeLock == row.ultracode)
    }

    @Test("各自特有的原因:模型 agentLacksFeature、Ultracode unreadable,別的控制項不會出現")
    func specificReasons() {
        let lacks = AgentControls(reported: .claude(ultracode: .value("off")), modelSwitchUnsupported: true)
        #expect(lacks.modelChoiceLock == .agentLacksFeature && lacks.permissionModeLock == nil && lacks.ultracodeLock == nil)
        let unreadable = AgentControls(reported: .claude(ultracode: .value(nil)))
        #expect(unreadable.ultracodeLock == .unreadable && unreadable.modelChoiceLock == nil && unreadable.permissionModeLock == nil)
    }
}
