import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Testing

/// Agent 控制(#561、#1406):目前值與可選項取自主機回報、停用規則,直接用值測,不搭主機替身。
@Suite("Agent 控制")
struct AgentControlsTests {
    private static func dialect(_ herdrName: String) -> ScreenDialect { AgentCatalog.profile(forHerdrName: herdrName).screen }

    private static let claude = dialect("claude")
    private static let codex = dialect("codex")
    private static let antigravity = dialect("agy")

    private static func controls(
        _ dialect: ScreenDialect, _ reported: ReportedAgentControls?, needsHostUpdate: Bool = false, link: AgentControls.Link = .init()
    ) -> AgentControls {
        AgentControls(dialect: dialect, reported: reported, needsHostUpdate: needsHostUpdate, link: link)
    }

    // MARK: 值:一律取自主機回報

    @Test("模型與 effort 取自主機回報:有顯示名稱用顯示名稱,否則把模型 id 轉成名稱")
    func modelAndEffortFromHost() {
        let claude = Self.controls(Self.claude, .claude(model: "claude-opus-4-7", effort: "high"))
        #expect(claude.modelName == HostSideDisplayFields.displayName(ofModel: "claude-opus-4-7"))
        #expect(claude.effortLevel == "high")
        #expect(claude.modelID == "claude-opus-4-7")

        let agy = Self.controls(Self.antigravity, .antigravity(model: "Gemini 4 Neon", effort: "max"))
        #expect(agy.modelName == "Gemini 4 Neon")
        #expect(agy.effortLevel == "max")
    }

    @Test("主機讀不出(unknown)或沒有這項控制(unsupported):沒有值,不猜")
    func unknownAndUnsupportedHaveNoValue() {
        let unknown = Self.controls(Self.claude, .claude(model: nil, effort: nil, mode: nil))
        #expect(unknown.modelName == nil)
        #expect(unknown.effortLevel == nil)
        #expect(unknown.permissionMode == nil)

        let codex = Self.controls(Self.codex, .codex())
        #expect(codex.permissionMode == nil)
        #expect(codex.permissionModeOptions.isEmpty)
    }

    @Test("不認得的 state 當 unknown;不認得的權限模式值沒有目前模式")
    func unrecognizedValues() {
        let weird = ReportedAgentControls(
            model: ReportedControl(state: .known, value: ""), effort: ReportedControl(state: .unknown),
            permissionMode: ReportedControl(state: .known, value: "somethingNew"))
        let controls = Self.controls(Self.claude, weird)
        #expect(controls.modelName == nil, "空值不當成模型")
        #expect(controls.permissionMode == nil)
    }

    @Test("膠囊摘要:有 effort 加在後面,都沒有是 nil")
    func summary() {
        let both = Self.controls(Self.claude, .claude(model: "claude-opus-4-7", effort: "medium"))
        #expect(both.modelSummary?.hasSuffix(" · \(String(localized: "Medium"))") == true)
        let modelOnly = Self.controls(Self.claude, .claude(model: "claude-opus-4-7", effort: nil))
        #expect(modelOnly.modelSummary == modelOnly.modelName)
        #expect(Self.controls(Self.claude, .claude(model: nil, effort: nil)).modelSummary == nil)
        #expect(Self.controls(Self.claude, nil).modelSummary == nil)
    }

    // MARK: 權限模式

    @Test("權限模式取自主機回報")
    func permissionModeFromHost() {
        #expect(Self.controls(Self.claude, .claude(mode: "plan")).permissionMode == .plan)
        #expect(Self.controls(Self.antigravity, .antigravity(mode: "auto")).permissionMode == .auto)
    }

    @Test("剛切換:主機回報的值還是切換當下那個就先顯示切到的,值一變以主機為準")
    func switchedModeHoldsOnlyWhileHostValueUnchanged() {
        let switched = AgentControls.SwitchedMode(mode: .acceptEdits, reportedValue: "normal")
        let same = AgentControls(dialect: Self.claude, reported: .claude(mode: "normal"), switched: switched)
        #expect(same.permissionMode == .acceptEdits)
        let changed = AgentControls(dialect: Self.claude, reported: .claude(mode: "plan"), switched: switched)
        #expect(changed.permissionMode == .plan)
    }

    // MARK: 可選項

    @Test("輪替選項取自主機回報,app 不過濾也不補;目前是 dontAsk 時多一列只顯示的它")
    func options() {
        let base = Self.controls(Self.claude, .claude(mode: "normal"))
        #expect(base.permissionModeOptions == [.normal, .acceptEdits, .plan])

        let withBypass = Self.controls(Self.claude, .claude(mode: "normal", options: ["normal", "acceptEdits", "plan", "bypassPermissions"]))
        #expect(withBypass.permissionModeOptions == [.normal, .acceptEdits, .plan, .bypassPermissions])

        let dontAsk = Self.controls(Self.claude, .claude(mode: "dontAsk"))
        #expect(dontAsk.permissionModeOptions == [.normal, .acceptEdits, .plan, .dontAsk])

        let agy = Self.controls(Self.antigravity, .antigravity())
        #expect(agy.permissionModeOptions == [.normal, .acceptEdits, .plan, .auto])

        // 主機沒給清單:app 不自己猜。
        #expect(Self.controls(Self.claude, .claude(options: [])).permissionModeOptions.isEmpty)
        #expect(Self.controls(Self.claude, nil).permissionModeOptions.isEmpty)
    }

    // MARK: 主機服務太舊

    @Test("主機沒宣告 agent_controls:沒有任何值,兩種停用原因都是需要更新主機服務")
    func hostUpdateRequired() {
        let controls = Self.controls(Self.claude, .claude(mode: "plan"), needsHostUpdate: true)
        #expect(controls.needsHostUpdate)
        #expect(controls.modelName == nil)
        #expect(controls.permissionMode == nil)
        #expect(controls.permissionModeLock == .hostServiceOutdated)
        #expect(controls.modelChoiceLock == .hostServiceOutdated)
        #expect(!controls.canSwitchPermissionMode(isSwitching: false))
    }

    // MARK: 停用原因(一套)

    @Test("停用原因表:唯讀 > 離線 > 等你回覆 > 工作中(只有閒置才能切換的 Agent)")
    func lockTable() {
        typealias Link = AgentControls.Link
        let rows: [(ScreenDialect, Link, AgentControls.PermissionModeLock?)] = [
            (Self.claude, Link(), nil),
            (Self.claude, Link(agentStatus: .working), nil),
            (Self.claude, Link(agentStatus: .blocked), .waitingForYou),
            (Self.claude, Link(isReadOnly: true, isOffline: true, agentStatus: .blocked), .readOnlyDevice),
            (Self.claude, Link(isOffline: true, agentStatus: .blocked), .offline),
            (Self.antigravity, Link(agentStatus: .working), .working),
            (Self.antigravity, Link(agentStatus: .blocked), .waitingForYou),
            (Self.antigravity, Link(agentStatus: .done), nil),
        ]
        for (dialect, link, expected) in rows {
            let controls = AgentControls(dialect: dialect, reported: nil, link: link)
            #expect(controls.permissionModeLock == expected, "\(dialect.name) \(link)")
        }
    }

    @Test("能不能切換:支援、讀到目前模式、沒在切換、沒有停用原因")
    func canSwitch() {
        let reported = ReportedAgentControls.claude(mode: "normal")
        let ok = Self.controls(Self.claude, reported)
        #expect(ok.canSwitchPermissionMode(isSwitching: false))
        #expect(!ok.canSwitchPermissionMode(isSwitching: true))
        #expect(!Self.controls(Self.claude, .claude(mode: nil)).canSwitchPermissionMode(isSwitching: false))
        #expect(!Self.controls(Self.claude, reported, link: .init(isReadOnly: true)).canSwitchPermissionMode(isSwitching: false))
        // Codex 沒有權限模式切換
        #expect(!Self.controls(Self.codex, reported).canSwitchPermissionMode(isSwitching: false))
    }

    // MARK: 顯示

    @Test("膠囊顯示:主機回報有權限模式的顯示,Codex 要讀到模型;還沒讀到主機回報都先不顯示")
    func displays() {
        let claudeBare = Self.controls(Self.claude, nil)
        #expect(!claudeBare.showsModelCapsule)
        #expect(Self.controls(Self.claude, .claude()).showsModelCapsule)
        let codexBare = Self.controls(Self.codex, nil)
        #expect(!codexBare.showsModelCapsule)
        let codexModel = Self.controls(Self.codex, .codex(model: "gpt-5.5", approvalPolicy: "on-request"))
        #expect(codexModel.showsModelCapsule)
        #expect(codexModel.approvalPolicy == "on-request")
        #expect(claudeBare.approvalPolicy == nil)
    }

    @Test("能開模型選擇:Claude 閒置才行,唯讀、離線、工作中、有提問、面板、送出中、選擇中都不行,Codex 不行")
    func canChooseModel() {
        func claude(_ link: AgentControls.Link = .init(agentStatus: .idle)) -> AgentControls {
            AgentControls(dialect: Self.claude, reported: nil, link: link)
        }
        let open = AgentControls.ChooseModelInputs()
        #expect(claude().canChooseModel(open))
        #expect(!claude(.init(isReadOnly: true, agentStatus: .idle)).canChooseModel(open))
        #expect(!claude(.init(isOffline: true, agentStatus: .idle)).canChooseModel(open))
        #expect(!claude(.init(hasPrompt: true, agentStatus: .idle)).canChooseModel(open))
        #expect(!claude(.init(agentStatus: .working)).canChooseModel(open))
        #expect(!claude(.init(agentStatus: .blocked)).canChooseModel(open))
        #expect(!claude().canChooseModel(.init(hasTarget: false)))
        #expect(!claude().canChooseModel(.init(isSending: true)))
        #expect(!claude().canChooseModel(.init(hasPanel: true)))
        #expect(!claude().canChooseModel(.init(isChoosingModel: true)))
        let codex = AgentControls(dialect: Self.codex, reported: nil, link: .init(agentStatus: .idle))
        #expect(!codex.canChooseModel(open))
    }

    // MARK: 這個 Agent 支不支援:以主機回報為準

    @Test("有沒有權限模式看主機的 state,不看 Agent 方言:Claude 方言收到 unsupported 就沒有;Codex 方言收到 known 就有")
    func supportFollowsHostState() {
        let unsupported = ReportedAgentControls(
            model: .value("claude-opus-4-7"), effort: .value("medium"), permissionMode: ReportedControl(state: .unsupported))
        #expect(!Self.controls(Self.claude, unsupported).supportsPermissionMode)
        #expect(!Self.controls(Self.claude, unsupported).canSwitchPermissionMode(isSwitching: false))
        #expect(Self.controls(Self.codex, .claude()).supportsPermissionMode)
        #expect(!Self.controls(Self.claude, nil).supportsPermissionMode, "還沒讀到主機回報:先不顯示")
        #expect(Self.controls(Self.claude, nil, needsHostUpdate: true).supportsPermissionMode, "主機太舊:顯示並說明需要更新")
    }

    @Test("模型膠囊:有權限模式、或主機讀到模型才顯示;Codex 沒讀到模型就不顯示")
    func capsuleFollowsHost() {
        #expect(Self.controls(Self.claude, .claude(model: nil)).showsModelCapsule)
        #expect(Self.controls(Self.codex, .codex()).showsModelCapsule)
        let codexUnknown = ReportedAgentControls(
            model: ReportedControl(state: .unknown), effort: ReportedControl(state: .unknown),
            permissionMode: ReportedControl(state: .unsupported))
        #expect(!Self.controls(Self.codex, codexUnknown).showsModelCapsule)
    }

    @Test("effort 選項取自主機;來源是 default 時標出來")
    func effortOptionsFromHost() {
        let catalog = ReportedAgentControls(
            model: .value("m"), effort: .value("low"), permissionMode: .value("normal"),
            effortOptions: ["low", "high"], effortOptionsSource: "catalog")
        #expect(Self.controls(Self.claude, catalog).effortOptions == ["low", "high"])
        #expect(!Self.controls(Self.claude, catalog).effortOptionsAreDefault)
        #expect(Self.controls(Self.claude, .claude()).effortOptionsAreDefault)
        #expect(Self.controls(Self.claude, nil).effortOptions.isEmpty)
    }

    // MARK: SwitchedMode 的結束條件

    @Test("SwitchedMode:主機值變了就跟上;連續讀到舊值 maximumReads 次就過期")
    func switchedModeLifecycle() {
        var switched = AgentControls.SwitchedMode(mode: .plan, reportedValue: "normal")
        #expect(switched.afterRead(hostValue: "acceptEdits") == .caughtUp)
        #expect(switched.afterRead(hostValue: nil) == .caughtUp, "讀不出來也不是舊值")
        for _ in 1..<AgentControls.SwitchedMode.maximumReads {
            guard case .keep(let next) = switched.afterRead(hostValue: "normal") else {
                Issue.record("未達上限應該繼續保留")
                return
            }
            switched = next
        }
        #expect(switched.afterRead(hostValue: "normal") == .expired)
    }
}
