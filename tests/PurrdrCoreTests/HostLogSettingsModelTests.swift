import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrSSH
import Synchronization
import Testing

/// 主機首頁的事件日誌與 hook 設定(#784):用量、改期限、清除、單獨關閉 hook;關閉與清除要確認，唯讀裝置不能改。
/// 連線用記憶體替身(線上格式由 `HTTPSHostLogManagementTests` 驗)。
@MainActor
@Suite("主機首頁：事件日誌與 hook 設定")
struct HostLogSettingsModelTests {
    /// 沒有通道的底層連線:只有 `HostLogManaging` 與唯讀、版本是替身自己回答的。
    private struct NoChannel: HostChannel {
        func execute(_ command: String) async throws -> any ExecSession { throw HostServiceError.unsupported("test") }
        func openPTY(_ request: PTYRequest) async throws -> any PTYSession { throw HostServiceError.unsupported("test") }
    }

    private final class Recorder: Sendable {
        private let state = Mutex<(journal: JournalState, hooks: ClaudeHooksState, calls: [String])>(
            (JournalState(retention: .days30, usedBytes: 1_048_576, capacityBytes: 2_147_483_648),
             ClaudeHooksState(isActive: true, claudeFound: true), []))

        var calls: [String] { state.withLock { $0.calls } }

        func record(_ call: String) { state.withLock { $0.calls.append(call) } }

        func journal() -> JournalState { state.withLock { $0.journal } }

        func updateJournal(_ change: (inout JournalState) -> Void) -> JournalState {
            state.withLock {
                change(&$0.journal)
                return $0.journal
            }
        }

        func hooks() -> ClaudeHooksState { state.withLock { $0.hooks } }

        func setHooks(_ hooks: ClaudeHooksState) { state.withLock { $0.hooks = hooks } }

        func setJournal(_ journal: JournalState) { state.withLock { $0.journal = journal } }
    }

    private struct LogConnection: ForwardingHostConnection, HostLogManaging {
        let base: any HostConnection = SSHHostConnection(channel: NoChannel())
        let recorder: Recorder
        var readOnly = false
        var tooOld = false
        var removeHooksFails = false
        var statusFails = false

        func isReadOnlyDevice() async throws -> Bool { readOnly }

        func journalState() async throws -> JournalState {
            if tooOld { throw HostServiceError.hostServiceUpdateRequired(.eventJournal, installedVersion: "0.18.0") }
            if statusFails { throw HostServiceError.unexpectedResponse }
            return recorder.journal()
        }

        func setJournalRetention(_ retention: JournalRetention) async throws -> JournalState {
            recorder.record("set_retention:\(retention.rawValue)")
            return recorder.updateJournal {
                $0.retention = retention
                if retention == .off { $0.usedBytes = 0 }
            }
        }

        func clearJournal() async throws -> JournalState {
            recorder.record("clear")
            return recorder.updateJournal { $0.usedBytes = 32 }
        }

        func claudeHooksState() async throws -> ClaudeHooksState { recorder.hooks() }

        func removeClaudeHooks() async throws -> ClaudeHooksState {
            recorder.record("remove_hooks")
            if removeHooksFails { throw HostLogError.hostWriteFailed("settings changed") }
            recorder.setHooks(ClaudeHooksState(isActive: false, claudeFound: true))
            return recorder.hooks()
        }
    }

    private static func make(
        readOnly: Bool = false, tooOld: Bool = false, removeHooksFails: Bool = false, statusFails: Bool = false,
        journal: JournalState? = nil, hooks: ClaudeHooksState? = nil
    ) -> (HostLogSettingsModel, Recorder) {
        let recorder = Recorder()
        if let journal { recorder.setJournal(journal) }
        if let hooks { recorder.setHooks(hooks) }
        let connection = LogConnection(
            recorder: recorder, readOnly: readOnly, tooOld: tooOld, removeHooksFails: removeHooksFails, statusFails: statusFails)
        return (HostLogSettingsModel(connection: connection), recorder)
    }

    @Test("讀狀態：日誌用量與 hook 狀態都讀到，可以修改")
    func refreshLoadsJournalAndHooks() async {
        let (model, _) = Self.make()

        await model.refresh()

        #expect(model.content == .loaded(JournalState(retention: .days30, usedBytes: 1_048_576, capacityBytes: 2_147_483_648)))
        #expect(model.hooks == ClaudeHooksState(isActive: true, claudeFound: true))
        #expect(model.canChange)
        #expect(!model.isReadOnly)
    }

    @Test("主機服務太舊：顯示需要更新，不能改")
    func oldHostService() async {
        let (model, recorder) = Self.make(tooOld: true)

        await model.refresh()

        #expect(model.content == .needsNewerHostService)
        #expect(!model.canChange)
        #expect(recorder.calls.isEmpty)
    }

    @Test("改期限：直接送出，畫面顯示主機回報的期限")
    func chooseRetention() async {
        let (model, recorder) = Self.make()
        await model.refresh()

        await model.chooseRetention(.days90)

        #expect(recorder.calls == ["set_retention:days90"])
        guard case .loaded(let state) = model.content else { Issue.record("沒有狀態"); return }
        #expect(state.retention == .days90)
        #expect(model.pendingConfirmation == nil)
    }

    @Test("選目前的期限：不送出")
    func chooseCurrentRetention() async {
        let (model, recorder) = Self.make()
        await model.refresh()

        await model.chooseRetention(.days30)

        #expect(recorder.calls.isEmpty)
    }

    @Test("選關閉：先等確認，確認前不送出;確認後才送 off")
    func turnOffNeedsConfirmation() async {
        let (model, recorder) = Self.make()
        await model.refresh()

        await model.chooseRetention(.off)

        #expect(model.pendingConfirmation == .turnOffJournal)
        #expect(recorder.calls.isEmpty)

        await model.confirm()

        #expect(recorder.calls == ["set_retention:off"])
        guard case .loaded(let state) = model.content else { Issue.record("沒有狀態"); return }
        #expect(state.retention == .off)
        #expect(model.pendingConfirmation == nil)
    }

    @Test("取消確認：什麼都不送")
    func cancelSendsNothing() async {
        let (model, recorder) = Self.make()
        await model.refresh()
        await model.chooseRetention(.off)

        model.cancelConfirmation()

        #expect(model.pendingConfirmation == nil)

        await model.confirm()

        #expect(recorder.calls.isEmpty)
    }

    @Test("清除：先等確認;確認後送清除並顯示清除後的用量")
    func clearNeedsConfirmation() async {
        let (model, recorder) = Self.make()
        await model.refresh()

        model.requestClear()

        #expect(model.pendingConfirmation == .clearJournal)
        #expect(recorder.calls.isEmpty)

        await model.confirm()

        #expect(recorder.calls == ["clear"])
        guard case .loaded(let state) = model.content else { Issue.record("沒有狀態"); return }
        #expect(state.usedBytes == 32)
        #expect(model.pendingConfirmation == nil)
    }

    @Test("日誌已關閉：不能清除")
    func cannotClearWhenOff() async {
        let (model, _) = Self.make(journal: JournalState(retention: .off, usedBytes: 0, capacityBytes: 2_147_483_648))
        await model.refresh()

        model.requestClear()

        #expect(model.pendingConfirmation == nil)
        #expect(!model.canClear)
    }

    @Test("單獨關閉 hook：先等確認;確認後只送關閉 hook,日誌不動")
    func turnOffHookNeedsConfirmation() async {
        let (model, recorder) = Self.make()
        await model.refresh()

        model.requestTurnOffHook()

        #expect(model.pendingConfirmation == .turnOffHook)
        #expect(recorder.calls.isEmpty)

        await model.confirm()

        #expect(recorder.calls == ["remove_hooks"])
        #expect(model.hooks == ClaudeHooksState(isActive: false, claudeFound: true))
        guard case .loaded(let state) = model.content else { Issue.record("沒有狀態"); return }
        #expect(state.retention == .days30)
    }

    @Test("hook 沒裝：沒有可關閉的動作")
    func noHookToTurnOff() async {
        let (model, _) = Self.make(hooks: ClaudeHooksState(isActive: false, claudeFound: true))
        await model.refresh()

        model.requestTurnOffHook()

        #expect(model.pendingConfirmation == nil)
        #expect(!model.canTurnOffHook)
    }

    @Test("唯讀裝置：讀得到狀態，但改期限、清除、關閉 hook 都不能動，也不送出")
    func readOnlyDeviceCannotChange() async {
        let (model, recorder) = Self.make(readOnly: true)
        await model.refresh()

        await model.chooseRetention(.days90)
        await model.chooseRetention(.off)
        model.requestClear()
        model.requestTurnOffHook()
        await model.confirm()

        #expect(model.isReadOnly)
        #expect(!model.canChange)
        #expect(model.pendingConfirmation == nil)
        #expect(recorder.calls.isEmpty)
        guard case .loaded = model.content else { Issue.record("唯讀裝置也要讀得到狀態"); return }
    }

    @Test("改設定失敗：保留原狀態、顯示說明")
    func actionFailureKeepsState() async {
        let (model, _) = Self.make(removeHooksFails: true)
        await model.refresh()
        model.requestTurnOffHook()

        await model.confirm()

        #expect(model.hooks?.isActive == true)
        #expect(model.actionError != nil)
        #expect(model.pendingConfirmation == nil)
    }

    @Test("日誌讀不到：顯示失敗")
    func statusFailure() async {
        let (model, _) = Self.make(statusFails: true)

        await model.refresh()

        guard case .failed = model.content else { Issue.record("應該失敗：\(model.content)"); return }
    }
}
