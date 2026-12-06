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
        private let state = Mutex<(hooks: ClaudeHooksState, calls: [String], installResult: ClaudeHooksState?)>((ClaudeHooksState(isActive: true, claudeFound: true), [], nil))

        private let hangs = Mutex<(status: Bool, readOnly: Bool)>((false, false))

        var hangsStatus: Bool { hangs.withLock { $0.status } }
        var hangsReadOnly: Bool { hangs.withLock { $0.readOnly } }

        func setHangs(status: Bool = false, readOnly: Bool = false) { hangs.withLock { $0 = (status, readOnly) } }

        var calls: [String] { state.withLock { $0.calls } }

        func record(_ call: String) { state.withLock { $0.calls.append(call) } }

        var installResult: ClaudeHooksState? { state.withLock { $0.installResult } }

        func setInstallResult(_ hooks: ClaudeHooksState) { state.withLock { $0.installResult = hooks } }

        func hooks() -> ClaudeHooksState { state.withLock { $0.hooks } }

        func setHooks(_ hooks: ClaudeHooksState) { state.withLock { $0.hooks = hooks } }
    }

    private struct HooksConnection: ForwardingHostConnection, ClaudeHooksManaging {
        let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
        let recorder: Recorder
        var readOnly = false
        var tooOld = false
        var removeHooksFails = false
        var installHooksFails = false
        var statusFails = false

        /// 不回應取消的卡住:continuation 永遠不被 resume。
        static func hangForever() async {
            await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
        }

        func isReadOnlyDevice() async throws -> Bool {
            if recorder.hangsReadOnly { await Self.hangForever() }
            return readOnly
        }

        func claudeHooksState() async throws -> ClaudeHooksState {
            if tooOld { throw HostServiceError.hostServiceUpdateRequired(.claudeHooks, installedVersion: "0.18.0") }
            if recorder.hangsStatus { await Self.hangForever() }
            if statusFails { throw HostServiceError.unexpectedResponse }
            return recorder.hooks()
        }

        func installClaudeHooks() async throws -> ClaudeHooksState {
            recorder.record("install_hooks")
            if installHooksFails { throw ClaudeHooksError.hostWriteFailed("settings changed") }
            recorder.setHooks(recorder.installResult ?? ClaudeHooksState(isActive: true, claudeFound: true))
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
        readOnly: Bool = false, tooOld: Bool = false, removeHooksFails: Bool = false, installHooksFails: Bool = false, statusFails: Bool = false, statusHangs: Bool = false, readOnlyHangs: Bool = false,
        sleep: @escaping Sleep = Sleeping.task, hooks: ClaudeHooksState? = nil
    ) -> (ClaudeHooksSettingsModel, Recorder) {
        let recorder = Recorder()
        if let hooks { recorder.setHooks(hooks) }
        recorder.setHangs(status: statusHangs, readOnly: readOnlyHangs)
        let connection = HooksConnection(
            recorder: recorder, readOnly: readOnly, tooOld: tooOld, removeHooksFails: removeHooksFails, installHooksFails: installHooksFails, statusFails: statusFails)
        return (ClaudeHooksSettingsModel(connection: connection, sleep: sleep), recorder)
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

        await model.acceptTurnOff()?.value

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
        await model.acceptTurnOff()?.value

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
        await model.acceptTurnOff()?.value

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

        await model.acceptTurnOff()?.value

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

    // MARK: - #989 讀取期限

    @Test("讀狀態卡住:期限到轉成失敗(可重試),不再永遠停在載入中")
    func refreshHangTimesOut() async {
        let sleeper = RecordingSleeper(fires: { _ in true })
        let (model, _) = Self.make(statusHangs: true, sleep: sleeper.sleep)

        await model.refresh()

        guard case .failed = model.content else { Issue.record("卡住的讀取要在期限到轉成失敗:\(model.content)"); return }
    }

    @Test("先問唯讀就卡住(撥號卡住):同樣在期限到轉成失敗")
    func readOnlyProbeHangTimesOut() async {
        let sleeper = RecordingSleeper(fires: { _ in true })
        let (model, _) = Self.make(readOnlyHangs: true, sleep: sleeper.sleep)

        await model.refresh()

        guard case .failed = model.content else { Issue.record("唯讀探測卡住也要轉成失敗:\(model.content)"); return }
    }

    @Test("同一個 model:卡住 → 逾時 → 主機恢復 → 重讀就讀得到")
    func retryAfterTimeout() async {
        let sleeper = RecordingSleeper(fires: { _ in true })
        let (model, recorder) = Self.make(statusHangs: true, sleep: sleeper.sleep)
        await model.refresh()
        guard case .failed = model.content else { Issue.record("第一次應逾時:\(model.content)"); return }

        recorder.setHangs()
        await model.refresh()

        #expect(model.content == .loaded(ClaudeHooksState(isActive: true, claudeFound: true)))
    }

    // MARK: - #989 開啟入口

    private static let notInstalled = ClaudeHooksState(isActive: false, claudeFound: true)

    @Test("hook 沒裝:可以開啟;先等同意,同意後才送 install")
    func installNeedsConsent() async {
        let (model, recorder) = Self.make(hooks: Self.notInstalled)
        await model.refresh()

        #expect(model.canInstall)
        model.requestInstall()
        #expect(model.isConfirmingInstall)
        #expect(recorder.calls.isEmpty)

        await model.acceptInstall()?.value

        #expect(recorder.calls == ["install_hooks"])
        #expect(model.content == .loaded(ClaudeHooksState(isActive: true, claudeFound: true)))
        #expect(!model.isConfirmingInstall)
        #expect(!model.canInstall)
        #expect(model.canTurnOff)
    }

    @Test("取消同意:什麼都不送")
    func cancelInstallSendsNothing() async {
        let (model, recorder) = Self.make(hooks: Self.notInstalled)
        await model.refresh()
        model.requestInstall()

        model.cancelConfirmation()
        await model.acceptInstall()?.value

        #expect(!model.isConfirmingInstall)
        #expect(recorder.calls.isEmpty)
    }

    @Test("hook 已裝:沒有開啟動作")
    func noInstallWhenActive() async {
        let (model, _) = Self.make()
        await model.refresh()

        model.requestInstall()

        #expect(!model.canInstall)
        #expect(!model.isConfirmingInstall)
    }

    @Test("唯讀裝置:不能開啟,也不送出")
    func readOnlyCannotInstall() async {
        let (model, recorder) = Self.make(readOnly: true, hooks: Self.notInstalled)
        await model.refresh()

        model.requestInstall()
        await model.acceptInstall()?.value

        #expect(!model.canInstall)
        #expect(recorder.calls.isEmpty)
    }

    @Test("設定被鎖或沒有 Claude Code:不能開啟")
    func lockedOrMissingCannotInstall() async {
        let (locked, _) = Self.make(hooks: ClaudeHooksState(isActive: false, claudeFound: true, lockedReason: "disableAllHooks is set"))
        await locked.refresh()
        let (missing, _) = Self.make(hooks: ClaudeHooksState(isActive: false, claudeFound: false))
        await missing.refresh()

        #expect(!locked.canInstall)
        #expect(!missing.canInstall)
    }

    @Test("開啟失敗:保留原狀態、顯示說明")
    func installFailureKeepsState() async {
        let (model, _) = Self.make(installHooksFails: true, hooks: Self.notInstalled)
        await model.refresh()
        model.requestInstall()

        await model.acceptInstall()?.value

        #expect(model.content == .loaded(Self.notInstalled))
        #expect(model.actionError != nil)
    }

    @Test("開啟後主機仍回沒裝(被鎖):顯示說明而非假裝成功")
    func installStillInactiveExplains() async {
        let (model, recorder) = Self.make(hooks: Self.notInstalled)
        await model.refresh()
        recorder.setInstallResult(ClaudeHooksState(isActive: false, claudeFound: true, lockedReason: "managed settings"))
        model.requestInstall()

        await model.acceptInstall()?.value

        #expect(model.actionError != nil)
    }
}
