import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrSSH
import PurrdrTestSupport
import Synchronization
import Testing

/// 主機首頁的 Claude Code hook 設定(#784):看有沒有裝、單獨關閉;關閉要確認，唯讀裝置不能改。
/// 連線用記憶體替身(線上格式由 `HTTPSClaudeHooksManagementTests` 驗)。
@MainActor
@Suite("主機首頁：Claude Code hook 設定", .timeLimit(.minutes(1)))
struct ClaudeHooksSettingsModelTests {
    /// 沒有通道的底層連線:只有 `ClaudeHooksManaging` 與唯讀、版本是替身自己回答的。
    private struct NoChannel: HostChannel {
        func execute(_ command: String) async throws -> any ExecSession { throw HostServiceError.unsupported("test") }
        func openPTY(_ request: PTYRequest) async throws -> any PTYSession { throw HostServiceError.unsupported("test") }
    }

    private final class Recorder: Sendable {
        private let state = Mutex<(hooks: ClaudeHooksState, calls: [String])>((ClaudeHooksState(isActive: true, claudeFound: true), []))

        var calls: [String] { state.withLock { $0.calls } }

        func record(_ call: String) { state.withLock { $0.calls.append(call) } }

        func hooks() -> ClaudeHooksState { state.withLock { $0.hooks } }

        func setHooks(_ hooks: ClaudeHooksState) { state.withLock { $0.hooks = hooks } }
    }

    private struct HooksConnection: ForwardingHostConnection, ClaudeHooksManaging {
        let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
        let recorder: Recorder
        var readOnly = false
        var tooOld = false
        var removeHooksFails = false
        var statusFails = false

        func isReadOnlyDevice() async throws -> Bool { readOnly }

        func claudeHooksState() async throws -> ClaudeHooksState {
            if tooOld { throw HostServiceError.hostServiceUpdateRequired(.claudeHooks, installedVersion: "0.18.0") }
            if statusFails { throw HostServiceError.unexpectedResponse }
            return recorder.hooks()
        }

        func removeClaudeHooks() async throws -> ClaudeHooksState {
            recorder.record("remove_hooks")
            if removeHooksFails { throw ClaudeHooksError.hostWriteFailed("settings changed") }
            recorder.setHooks(ClaudeHooksState(isActive: false, claudeFound: true))
            return recorder.hooks()
        }
    }

    private static func make(
        readOnly: Bool = false, tooOld: Bool = false, removeHooksFails: Bool = false, statusFails: Bool = false,
        hooks: ClaudeHooksState? = nil
    ) -> (ClaudeHooksSettingsModel, Recorder) {
        let recorder = Recorder()
        if let hooks { recorder.setHooks(hooks) }
        let connection = HooksConnection(
            recorder: recorder, readOnly: readOnly, tooOld: tooOld, removeHooksFails: removeHooksFails, statusFails: statusFails)
        return (ClaudeHooksSettingsModel(connection: connection), recorder)
    }

    @Test("讀狀態：hook 狀態讀到，可以關閉")
    func refreshLoadsHooks() async {
        let (model, _) = Self.make()

        await model.refresh()

        #expect(model.content == .loaded(ClaudeHooksState(isActive: true, claudeFound: true)))
        #expect(model.canTurnOff)
        #expect(!model.isReadOnly)
    }

    @Test("主機服務太舊：顯示需要更新，不能改")
    func oldHostService() async {
        let (model, recorder) = Self.make(tooOld: true)

        await model.refresh()

        #expect(model.content == .needsNewerHostService)
        #expect(!model.canTurnOff)
        #expect(recorder.calls.isEmpty)
    }

    @Test("關閉 hook：先等確認;確認後才送出")
    func turnOffNeedsConfirmation() async {
        let (model, recorder) = Self.make()
        await model.refresh()

        model.requestTurnOff()

        #expect(model.isConfirmingTurnOff)
        #expect(recorder.calls.isEmpty)

        await model.confirm()

        #expect(recorder.calls == ["remove_hooks"])
        #expect(model.content == .loaded(ClaudeHooksState(isActive: false, claudeFound: true)))
        #expect(!model.isConfirmingTurnOff)
    }

    @Test("取消確認：什麼都不送")
    func cancelSendsNothing() async {
        let (model, recorder) = Self.make()
        await model.refresh()
        model.requestTurnOff()

        model.cancelConfirmation()
        await model.confirm()

        #expect(!model.isConfirmingTurnOff)
        #expect(recorder.calls.isEmpty)
    }

    @Test("hook 沒裝：沒有可關閉的動作")
    func noHookToTurnOff() async {
        let (model, _) = Self.make(hooks: ClaudeHooksState(isActive: false, claudeFound: true))
        await model.refresh()

        model.requestTurnOff()

        #expect(!model.isConfirmingTurnOff)
        #expect(!model.canTurnOff)
    }

    @Test("唯讀裝置：讀得到狀態，但不能關閉，也不送出")
    func readOnlyDeviceCannotChange() async {
        let (model, recorder) = Self.make(readOnly: true)
        await model.refresh()

        model.requestTurnOff()
        await model.confirm()

        #expect(model.isReadOnly)
        #expect(!model.canTurnOff)
        #expect(!model.isConfirmingTurnOff)
        #expect(recorder.calls.isEmpty)
        guard case .loaded = model.content else { Issue.record("唯讀裝置也要讀得到狀態"); return }
    }

    @Test("改設定失敗：保留原狀態、顯示說明")
    func actionFailureKeepsState() async {
        let (model, _) = Self.make(removeHooksFails: true)
        await model.refresh()
        model.requestTurnOff()

        await model.confirm()

        #expect(model.content == .loaded(ClaudeHooksState(isActive: true, claudeFound: true)))
        #expect(model.actionError != nil)
        #expect(!model.isConfirmingTurnOff)
    }

    @Test("狀態讀不到：顯示失敗")
    func statusFailure() async {
        let (model, _) = Self.make(statusFails: true)

        await model.refresh()

        guard case .failed = model.content else { Issue.record("應該失敗：\(model.content)"); return }
    }
}
