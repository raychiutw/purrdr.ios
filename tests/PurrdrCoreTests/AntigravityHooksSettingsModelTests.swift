import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// 主機設定頁 Agent → Antigravity 的手機核准開關(#970):同意前不寫主機、唯讀不能改、失敗說明原因。
@MainActor
@Suite("Antigravity 手機核准設定", .timeLimit(.minutes(1)))
struct AntigravityHooksSettingsModelTests {
    private final class Recorder: Sendable {
        private let state = Mutex<(hooks: AntigravityHooksState, calls: [String], installResult: AntigravityHooksState?)>(
            (AntigravityHooksState(isActive: false, antigravityFound: true), [], nil))
        var calls: [String] { state.withLock { $0.calls } }
        func record(_ call: String) { state.withLock { $0.calls.append(call) } }
        func hooks() -> AntigravityHooksState { state.withLock { $0.hooks } }
        func setHooks(_ hooks: AntigravityHooksState) { state.withLock { $0.hooks = hooks } }
        var installResult: AntigravityHooksState? { state.withLock { $0.installResult } }
        func setInstallResult(_ hooks: AntigravityHooksState) { state.withLock { $0.installResult = hooks } }
    }

    private struct HooksConnection: ForwardingHostConnection, AntigravityHooksManaging {
        let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
        let recorder: Recorder
        var readOnly = false
        var tooOld = false
        var installFails = false
        var statusHangs = false
        var readOnlyFails = false
        var installError: AntigravityHooksError = .hostWriteFailed("changed")

        func isReadOnlyDevice() async throws -> Bool {
            if readOnlyFails { throw HostServiceError.connectionLost }
            return readOnly
        }

        func antigravityHooksState() async throws -> AntigravityHooksState {
            if tooOld { throw HostServiceError.hostServiceUpdateRequired(.antigravityApproval, installedVersion: "0.22.0") }
            if statusHangs { await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in } }
            return recorder.hooks()
        }

        func installAntigravityHooks() async throws -> AntigravityHooksState {
            recorder.record("install")
            if installFails { throw installError }
            recorder.setHooks(recorder.installResult ?? AntigravityHooksState(isActive: true, antigravityFound: true))
            return recorder.hooks()
        }

        func removeAntigravityHooks() async throws -> AntigravityHooksState {
            recorder.record("remove")
            recorder.setHooks(AntigravityHooksState(isActive: false, antigravityFound: true))
            return recorder.hooks()
        }
    }

    private static func make(
        readOnly: Bool = false, tooOld: Bool = false, installFails: Bool = false, statusHangs: Bool = false, readOnlyFails: Bool = false,
        installError: AntigravityHooksError = .hostWriteFailed("changed"),
        sleep: @escaping Sleep = Sleeping.task, hooks: AntigravityHooksState? = nil
    ) -> (AntigravityHooksSettingsModel, Recorder) {
        let recorder = Recorder()
        if let hooks { recorder.setHooks(hooks) }
        let connection = HooksConnection(recorder: recorder, readOnly: readOnly, tooOld: tooOld, installFails: installFails, statusHangs: statusHangs, readOnlyFails: readOnlyFails, installError: installError)
        return (AntigravityHooksSettingsModel(connection: connection, sleep: sleep), recorder)
    }

    private static let active = AntigravityHooksState(isActive: true, antigravityFound: true)

    @Test("沒開:同意前不送 install,同意後才送")
    func installNeedsConsent() async {
        let (model, recorder) = Self.make()
        await model.refresh()

        #expect(model.canInstall)
        model.requestInstall()
        #expect(model.isConfirmingInstall)
        #expect(recorder.calls.isEmpty)

        await model.acceptInstall()?.value

        #expect(recorder.calls == ["install"])
        #expect(model.content == .loaded(Self.active))
        #expect(model.canTurnOff)
    }

    @Test("按下同意後對話框立刻收起(取消回呼晚於按鈕動作):照樣送出,不被收起吃掉")
    func acceptSurvivesDialogDismissal() async {
        let (model, recorder) = Self.make()
        await model.refresh()
        model.requestInstall()

        let task = model.acceptInstall()
        model.cancelConfirmation()  // 系統在按鈕動作之後把 isPresented 設回 false
        await task?.value

        #expect(recorder.calls == ["install"])
        #expect(model.content == .loaded(Self.active))
    }

    @Test("關閉:同樣不被對話框收起吃掉")
    func turnOffSurvivesDialogDismissal() async {
        let (model, recorder) = Self.make(hooks: Self.active)
        await model.refresh()
        model.requestTurnOff()

        let task = model.acceptTurnOff()
        model.cancelConfirmation()
        await task?.value

        #expect(recorder.calls == ["remove"])
    }

    @Test("取消同意:什麼都不送")
    func cancelSendsNothing() async {
        let (model, recorder) = Self.make()
        await model.refresh()
        model.requestInstall()

        model.cancelConfirmation()
        await model.acceptInstall()?.value

        #expect(recorder.calls.isEmpty)
    }

    @Test("關閉:先確認,確認後才送 remove")
    func turnOffNeedsConfirmation() async {
        let (model, recorder) = Self.make(hooks: Self.active)
        await model.refresh()

        model.requestTurnOff()
        #expect(model.isConfirmingTurnOff)
        #expect(recorder.calls.isEmpty)
        await model.acceptTurnOff()?.value

        #expect(recorder.calls == ["remove"])
        #expect(model.content == .loaded(AntigravityHooksState(isActive: false, antigravityFound: true)))
    }

    @Test("唯讀裝置:讀得到,不能開也不送")
    func readOnly() async {
        let (model, recorder) = Self.make(readOnly: true)
        await model.refresh()

        model.requestInstall()
        await model.acceptInstall()?.value

        #expect(model.isReadOnly)
        #expect(!model.canInstall)
        #expect(recorder.calls.isEmpty)
    }

    @Test("設定被鎖或沒有 Antigravity:不能開")
    func lockedOrMissing() async {
        let (locked, _) = Self.make(hooks: AntigravityHooksState(isActive: false, antigravityFound: true, lockedReason: "read-only"))
        await locked.refresh()
        let (missing, _) = Self.make(hooks: AntigravityHooksState(isActive: false, antigravityFound: false))
        await missing.refresh()

        #expect(!locked.canInstall)
        #expect(!missing.canInstall)
    }

    @Test("主機服務沒有這項功能:顯示需要更新")
    func oldHostService() async {
        let (model, recorder) = Self.make(tooOld: true)
        await model.refresh()

        #expect(model.content == .needsNewerHostService)
        #expect(!model.canInstall)
        #expect(recorder.calls.isEmpty)
    }

    @Test("開啟失敗:保留原狀態、顯示說明")
    func installFailure() async {
        let (model, _) = Self.make(installFails: true)
        await model.refresh()
        model.requestInstall()

        await model.acceptInstall()?.value

        #expect(model.content == .loaded(AntigravityHooksState(isActive: false, antigravityFound: true)))
        #expect(model.actionError != nil)
    }

    @Test("開啟後主機仍回沒裝(被鎖):說明而非假裝成功")
    func installStillInactive() async {
        let (model, recorder) = Self.make()
        await model.refresh()
        recorder.setInstallResult(AntigravityHooksState(isActive: false, antigravityFound: true, lockedReason: "read-only"))
        model.requestInstall()

        await model.acceptInstall()?.value

        #expect(model.actionError != nil)
    }

    @Test("讀狀態卡住:期限到轉成失敗(可重試)")
    func hangTimesOut() async {
        let sleeper = RecordingSleeper(fires: { _ in true })
        let (model, _) = Self.make(statusHangs: true, sleep: sleeper.sleep)

        await model.refresh()

        guard case .failed = model.content else { Issue.record("應轉成失敗:\(model.content)"); return }
    }

    @Test("讀不到是不是唯讀裝置:與 Claude Code hook、Codex 標題一致,先當可寫(真的送出才由主機拒絕,#1065)")
    func readOnlyProbeFailureIsTreatedAsWritable() async {
        let (model, recorder) = Self.make(readOnlyFails: true)

        await model.refresh()

        #expect(model.content == .loaded(AntigravityHooksState(isActive: false, antigravityFound: true)))
        #expect(!model.isReadOnly)
        #expect(model.canInstall)
        model.requestInstall()
        await model.acceptInstall()?.value
        #expect(recorder.calls.contains { $0.contains("install") })
    }

    @Test("找不到 Antigravity:isAntigravityMissing 為真、不能開;找得到就不是")
    func missingAntigravityIsReported() async {
        let (missing, _) = Self.make(hooks: AntigravityHooksState(isActive: false, antigravityFound: false))
        await missing.refresh()
        let (found, _) = Self.make()
        await found.refresh()

        #expect(missing.isAntigravityMissing)
        #expect(!missing.canInstall)
        #expect(!found.isAntigravityMissing)
    }

    @Test("開啟時主機回找不到 Antigravity:顯示白話說明(.antigravityNotFound 走得到)")
    func installNotFoundExplains() async {
        let (model, _) = Self.make(installFails: true, installError: .antigravityNotFound)
        await model.refresh()
        model.requestInstall()

        await model.acceptInstall()?.value

        let text = model.actionError?.text ?? ""
        #expect(text.contains("Antigravity"))
        #expect(text != HostErrorText.message(for: AntigravityHooksError.antigravityNotFound))
    }
}
