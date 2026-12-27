#if os(macOS)
import Foundation
import PurrdrCore
import Synchronization
import Testing

@testable import PurrdrFeatures

/// 啟用 Agent 的 model 行為(#1486、purrdr.host#378):開關送啟用或停用、用回覆更新狀態、唯讀與舊主機只改本機、再試一次重送。
@MainActor
@Suite("Agent 頁:啟用 Agent")
struct HostAgentActivationModelTests {
    /// 假的主機啟用登記:依序回預先給的狀態,記錄送了什麼。
    final class FakeActivation: AgentActivationManaging, @unchecked Sendable {
        enum Call: Equatable { case status, enable(AgentID), disable(AgentID) }
        var calls: [Call] = []
        var replies: [[AgentActivation]] = []
        var failure: (any Error)?
        private func next() throws -> [AgentActivation] {
            if let failure { throw failure }
            return replies.isEmpty ? [] : (replies.count > 1 ? replies.removeFirst() : replies[0])  // index:exempt 腳本的回覆至少一筆,removeFirst 只在多於一筆時
        }
        func agentActivations() async throws -> [AgentActivation] { calls.append(.status); return try next() }
        func enableAgent(_ agent: AgentID) async throws -> [AgentActivation] { calls.append(.enable(agent)); return try next() }
        func disableAgent(_ agent: AgentID) async throws -> [AgentActivation] { calls.append(.disable(agent)); return try next() }
        func registerAgents(_ agents: [AgentID]) async throws -> [AgentActivation] { try next() }
    }

    final class Saved { var values: [Set<AgentID>] = [] }

    static func claude(
        enabled: Bool = true, count: Int = 1, restart: Bool = false, items: [AgentActivation.Item] = [.init(kind: .agentIntegration, state: .installed)]
    ) -> AgentActivation {
        AgentActivation(agent: .claude, isEnabled: enabled, deviceCount: count, items: items, restartRequired: restart)
    }

    func model(
        _ fake: FakeActivation?, enabled: Set<AgentID> = [], advertises: Bool? = true, readOnly: Bool = false, saved: Saved = Saved()
    ) -> HostAgentSettingsModel {
        HostAgentSettingsModel(
            enabled: enabled, detect: { [.claude] }, save: { saved.values.append($0) }, activation: fake,
            advertises: { advertises }, isReadOnly: { readOnly })
    }

    @Test("打開開關:先改本機,再送啟用,畫面用回覆的狀態(需重開、另外幾支)")
    func enableSendsAndUsesReply() async {
        let fake = FakeActivation()
        fake.replies = [[Self.claude(count: 2, restart: true)]]
        let saved = Saved()
        let model = model(fake, saved: saved)
        await model.load()
        model.setEnabled(.claude, true)
        await model.settle()
        #expect(saved.values == [[.claude]])
        #expect(fake.calls == [.status, .enable(.claude)])
        #expect(model.row(for: .claude)?.activation?.deviceCount == 2)
        #expect(model.statusLine(for: .claude) == .restartAgent)
    }

    @Test("關掉開關:送停用;回覆沒啟用就不再顯示設定狀態")
    func disableSends() async {
        let fake = FakeActivation()
        fake.replies = [[Self.claude()], [Self.claude(enabled: false, count: 0)]]
        let model = model(fake, enabled: [.claude])
        await model.load()
        model.setEnabled(.claude, false)
        await model.settle()
        #expect(fake.calls == [.status, .disable(.claude)])
        #expect(model.row(for: .claude)?.activation?.isEnabled == false)
        #expect(model.statusLine(for: .claude) == .detected)
    }

    @Test("唯讀裝置只改本機、不送")
    func readOnlyDoesNotSend() async {
        let fake = FakeActivation()
        let saved = Saved()
        let model = model(fake, readOnly: true, saved: saved)
        await model.load()
        model.setEnabled(.claude, true)
        await model.settle()
        #expect(saved.values == [[.claude]])
        #expect(fake.calls == [.status])
    }

    @Test("主機服務沒宣告能力(太舊):只改本機、不送,狀態提示更新主機服務")
    func outdatedHostOnlyChangesLocal() async {
        let fake = FakeActivation()
        let saved = Saved()
        let model = model(fake, advertises: false, saved: saved)
        await model.load()
        model.setEnabled(.claude, true)
        await model.settle()
        #expect(saved.values == [[.claude]])
        #expect(fake.calls.isEmpty)
        #expect(model.statusLine(for: .claude) == .updateHostService)
        #expect(model.statusLine(for: .codex) == .updateHostService)
    }

    @Test("沒有主機服務連線:只改本機,不提示更新")
    func noConnectionOnlyChangesLocal() async {
        let saved = Saved()
        let model = model(nil, saved: saved)
        await model.load()
        model.setEnabled(.claude, true)
        await model.settle()
        #expect(saved.values == [[.claude]])
        #expect(model.statusLine(for: .claude) == .detected)
    }

    @Test("設定失敗:顯示失敗,「再試一次」重送啟用,成功後恢復")
    func retryResendsEnable() async {
        let fake = FakeActivation()
        let failed = Self.claude(items: [.init(kind: .agentIntegration, state: .failed, reason: "agent_integration_failed")])
        fake.replies = [[Self.claude(enabled: false, count: 0)], [failed], [Self.claude()]]
        let model = model(fake)
        await model.load()
        model.setEnabled(.claude, true)
        await model.settle()
        #expect(model.statusLine(for: .claude) == .setupFailed)
        model.retry(.claude)
        await model.settle()
        #expect(fake.calls == [.status, .enable(.claude), .enable(.claude)])
        #expect(model.statusLine(for: .claude) == .detected)
    }

    @Test("請求沒送到主機:本機選擇保留,顯示連不上並可再試")
    func requestFailureKeepsLocalChoice() async {
        let fake = FakeActivation()
        let model = model(fake)
        await model.load()
        fake.failure = HostServiceError.unreachable
        model.setEnabled(.claude, true)
        await model.settle()
        #expect(model.row(for: .claude)?.isEnabled == true)
        #expect(model.statusLine(for: .claude) == .requestFailed)
        fake.failure = nil
        fake.replies = [[Self.claude()]]
        model.retry(.claude)
        await model.settle()
        #expect(model.statusLine(for: .claude) == .detected)
    }

    @Test("停用失敗:本機已關、主機仍啟用,顯示連不上,再試一次重送停用")
    func disableFailureOffersRetry() async {
        let fake = FakeActivation()
        fake.replies = [[Self.claude()]]
        let model = model(fake, enabled: [.claude])
        await model.load()
        fake.failure = HostServiceError.unreachable
        model.setEnabled(.claude, false)
        await model.settle()
        #expect(model.row(for: .claude)?.isEnabled == false)
        #expect(model.statusLine(for: .claude) == .requestFailed)
        fake.failure = nil
        fake.replies = [[Self.claude(enabled: false, count: 0)]]
        model.retry(.claude)
        await model.settle()
        #expect(fake.calls == [.status, .disable(.claude), .disable(.claude)])
        #expect(model.statusLine(for: .claude) == .detected)
    }

    @Test("主機回了認不得的項目或原因碼:model 照樣顯示,並記一筆診斷(只記類別)")
    func unknownItemsAreReported() async {
        let fake = FakeActivation()
        let odd = Self.claude(items: [.init(kind: .unknown, state: .installed), .init(kind: .claudeHook, state: .locked, reason: "brand_new_code")])
        fake.replies = [[odd]]
        let reports = ReportBox()
        let model = HostAgentSettingsModel(
            enabled: [.claude], detect: { [.claude] }, save: { _ in }, activation: fake, advertises: { true }, isReadOnly: { false },
            reportUnknown: { reports.kinds.formUnion($0) })
        await model.load()
        #expect(model.statusLine(for: .claude) == .locked)
        #expect(model.lockedReason(for: .claude) == .unrecognized)
        #expect(reports.kinds == [.agentActivation])
    }

    final class ReportBox { var kinds: Set<InterpretationKind> = [] }

    @Test("被鎖住時,說明依原因碼挑;失敗共用一句")
    func lockedReasonPicksExplanation() async {
        let fake = FakeActivation()
        fake.replies = [[Self.claude(items: [.init(kind: .claudeHook, state: .locked, reason: "claude_settings_locked")])]]
        let model = model(fake, enabled: [.claude])
        await model.load()
        #expect(model.lockedReason(for: .claude) == .claudeSettingsLocked)
    }

    @Test("讀狀態沿用已記下的「需重開」,停用後清掉")
    func restartFlagSurvivesStatusRead() async {
        let fake = FakeActivation()
        fake.replies = [[Self.claude(enabled: false, count: 0)], [Self.claude(restart: true)], [Self.claude()], [Self.claude(enabled: false, count: 0)]]
        let model = model(fake)
        await model.load()
        model.setEnabled(.claude, true)
        await model.settle()
        await model.load()
        #expect(model.statusLine(for: .claude) == .restartAgent)
        model.setEnabled(.claude, false)
        await model.settle()
        #expect(model.row(for: .claude)?.activation?.restartRequired == false)
    }
}

/// 一句狀態的呈現規則(表格):優先序 需要更新主機服務 > 連不上 > 設定失敗 > 被鎖住 > 重開 > 另外 N 支 > 已偵測到／沒找到。
@Suite("Agent 一句狀態")
struct AgentRowStatusTests {
    typealias Item = AgentActivation.Item

    static func activation(
        enabled: Bool = true, count: Int = 1, restart: Bool = false, items: [Item] = []
    ) -> AgentActivation {
        AgentActivation(agent: .claude, isEnabled: enabled, deviceCount: count, items: items, restartRequired: restart)
    }

    struct Case: CustomTestStringConvertible {
        var name: String
        var input: AgentRowStatus.Input
        var expected: AgentRowStatus
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        .init(name: "主機太舊:每列都提示更新(優先於一切)",
              input: .init(isEnabled: true, detection: .detected, activation: activation(restart: true), support: .outdated, requestFailed: true),
              expected: .updateHostService),
        .init(name: "主機太舊、沒啟用也提示", input: .init(isEnabled: false, detection: .notDetected, activation: nil, support: .outdated),
              expected: .updateHostService),
        .init(name: "請求沒送到:優先於設定失敗",
              input: .init(isEnabled: true, detection: .detected, activation: activation(items: [.init(kind: .agentIntegration, state: .failed)]), support: .supported, requestFailed: true),
              expected: .requestFailed),
        .init(name: "設定失敗:優先於鎖住與重開",
              input: .init(isEnabled: true, detection: .detected,
                           activation: activation(restart: true, items: [.init(kind: .claudeHook, state: .locked), .init(kind: .agentIntegration, state: .failed)]),
                           support: .supported),
              expected: .setupFailed),
        .init(name: "被主機設定鎖住:優先於重開",
              input: .init(isEnabled: true, detection: .detected,
                           activation: activation(restart: true, items: [.init(kind: .claudeHook, state: .locked)]), support: .supported),
              expected: .locked),
        .init(name: "請在主機上重開:優先於另外幾支",
              input: .init(isEnabled: true, detection: .detected, activation: activation(count: 3, restart: true), support: .supported),
              expected: .restartAgent),
        .init(name: "另外 2 支裝置也在使用",
              input: .init(isEnabled: true, detection: .detected, activation: activation(count: 3), support: .supported),
              expected: .otherDevices(2)),
        .init(name: "只有這支啟用:已偵測到", input: .init(isEnabled: true, detection: .detected, activation: activation(), support: .supported),
              expected: .detected),
        .init(name: "Codex 標題設定失敗:顯示設定失敗",
              input: .init(isEnabled: true, detection: .detected, activation: activation(items: [.init(kind: .codexPaneTitle, state: .failed)]), support: .supported),
              expected: .setupFailed),
        .init(name: "Antigravity 手機核准被鎖住:顯示被鎖住",
              input: .init(isEnabled: true, detection: .detected, activation: activation(items: [.init(kind: .antigravityApproval, state: .locked)]), support: .supported),
              expected: .locked),
        .init(name: "Antigravity 用量讀取失敗:顯示設定失敗",
              input: .init(isEnabled: true, detection: .detected, activation: activation(items: [.init(kind: .antigravityUsage, state: .failed)]), support: .supported),
              expected: .setupFailed),
        .init(name: "停用請求沒送到(本機已關、主機仍啟用):顯示連不上並可再試",
              input: .init(isEnabled: false, detection: .detected, activation: activation(), support: .supported, requestFailed: true),
              expected: .requestFailed),
        .init(name: "沒啟用:不顯示失敗,只說偵測結果",
              input: .init(isEnabled: false, detection: .detected, activation: activation(enabled: false, count: 0, items: [.init(kind: .agentIntegration, state: .failed)]), support: .supported),
              expected: .detected),
        .init(name: "沒找到", input: .init(isEnabled: false, detection: .notDetected, activation: nil, support: .supported), expected: .notFound),
        .init(name: "還在偵測:不說", input: .init(isEnabled: true, detection: .checking, activation: nil, support: .unknown), expected: .none),
        .init(name: "偵測失敗:不說", input: .init(isEnabled: true, detection: .unknown, activation: nil, support: .unknown), expected: .none),
        .init(name: "不知道主機有沒有能力:不提示更新", input: .init(isEnabled: true, detection: .detected, activation: nil, support: .unknown),
              expected: .detected),
    ]

    @Test("呈現規則", arguments: cases)
    func resolves(_ testCase: Case) {
        #expect(AgentRowStatus.resolve(testCase.input) == testCase.expected)
    }

    @Test("只有設定失敗與請求失敗給「再試一次」,只有設定失敗給可拷貝的指令")
    func actions() {
        #expect(AgentRowStatus.setupFailed.offersRetry && AgentRowStatus.requestFailed.offersRetry)
        #expect(AgentRowStatus.setupFailed.showsManualCommand && !AgentRowStatus.requestFailed.showsManualCommand)
        #expect(!AgentRowStatus.locked.offersRetry && !AgentRowStatus.restartAgent.offersRetry)
    }
}
#endif
