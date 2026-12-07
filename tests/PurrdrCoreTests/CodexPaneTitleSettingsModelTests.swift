import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// 主機設定頁 Agent → Codex 的「Codex 標題設定」(#1014):同意前不寫主機、還原不用再問、唯讀不能改、失敗說明原因。
@MainActor
@Suite("Codex 標題設定", .timeLimit(.minutes(1)))
struct CodexPaneTitleSettingsModelTests {
    private final class Recorder: Sendable {
        private let state = Mutex<(setting: CodexPaneTitleSetting, calls: [String], restoreSkipped: CodexPaneTitleRestoreOutcome.Skipped?)>(
            (CodexPaneTitleSetting(state: .notEnabled, installedByPurrdr: false), [], nil))
        var calls: [String] { state.withLock { $0.calls } }
        func record(_ call: String) { state.withLock { $0.calls.append(call) } }
        func setting() -> CodexPaneTitleSetting { state.withLock { $0.setting } }
        func set(_ setting: CodexPaneTitleSetting) { state.withLock { $0.setting = setting } }
        private let readOnlyThrow = Mutex<Bool>(false)
        var installThrowsReadOnly: Bool { readOnlyThrow.withLock { $0 } }
        func setInstallThrowsReadOnly(_ value: Bool) { readOnlyThrow.withLock { $0 = value } }
        private let failure = Mutex<CodexPaneTitleError?>(nil)
        var installError: CodexPaneTitleError? { failure.withLock { $0 } }
        func setInstallError(_ error: CodexPaneTitleError?) { failure.withLock { $0 = error } }
        var restoreSkipped: CodexPaneTitleRestoreOutcome.Skipped? { state.withLock { $0.restoreSkipped } }
        func setRestoreSkipped(_ reason: CodexPaneTitleRestoreOutcome.Skipped) { state.withLock { $0.restoreSkipped = reason } }
    }

    private struct Connection: ForwardingHostConnection, CodexPaneTitleManaging {
        let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
        let recorder: Recorder
        var readOnly = false
        var tooOld = false
        var statusHangs = false
        var readOnlyFails = false

        func isReadOnlyDevice() async throws -> Bool {
            if readOnlyFails { throw HostServiceError.connectionLost }
            return readOnly
        }

        func codexPaneTitleSetting() async throws -> CodexPaneTitleSetting {
            if tooOld { throw HostServiceError.hostServiceUpdateRequired(.codexPaneTitle, installedVersion: "0.22.0") }
            if statusHangs { await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in } }
            return recorder.setting()
        }

        func installCodexPaneTitle() async throws -> CodexPaneTitleInstallOutcome {
            recorder.record("install")
            if recorder.installThrowsReadOnly { throw HostServiceError.readOnlyDevice }
            if let installError = recorder.installError { throw installError }
            // 與主機一樣:已開啟就不再動
            if recorder.setting().state != .enabled {
                recorder.set(CodexPaneTitleSetting(state: .enabled, installedByPurrdr: true, path: ".codex/config.toml"))
            }
            return CodexPaneTitleInstallOutcome(setting: recorder.setting(), restartRequired: true)
        }

        func restoreCodexPaneTitle() async throws -> CodexPaneTitleRestoreOutcome {
            recorder.record("restore")
            if let reason = recorder.restoreSkipped {
                return CodexPaneTitleRestoreOutcome(restored: false, skipped: reason, setting: recorder.setting())
            }
            recorder.set(CodexPaneTitleSetting(state: .notEnabled, installedByPurrdr: false))
            return CodexPaneTitleRestoreOutcome(restored: true, skipped: nil, setting: recorder.setting())
        }
    }

    private static let enabledByPurrdr = CodexPaneTitleSetting(state: .enabled, installedByPurrdr: true, path: ".codex/config.toml")
    private static let enabledByUser = CodexPaneTitleSetting(state: .enabled, installedByPurrdr: false, path: ".codex/config.toml")

    private static func make(
        readOnly: Bool = false, tooOld: Bool = false, installError: CodexPaneTitleError? = nil, statusHangs: Bool = false,
        readOnlyFails: Bool = false, sleep: @escaping Sleep = Sleeping.task, setting: CodexPaneTitleSetting? = nil
    ) -> (CodexPaneTitleSettingsModel, Recorder) {
        let recorder = Recorder()
        if let setting { recorder.set(setting) }
        recorder.setInstallError(installError)
        let connection = Connection(
            recorder: recorder, readOnly: readOnly, tooOld: tooOld, statusHangs: statusHangs, readOnlyFails: readOnlyFails)
        return (CodexPaneTitleSettingsModel(connection: connection, sleep: sleep), recorder)
    }

    @Test("沒開:每次都先確認,同意前不送 install,同意後才送,並提示要重開 Codex")
    func installNeedsConsent() async {
        let (model, recorder) = Self.make()
        await model.refresh()

        #expect(model.canInstall)
        model.requestInstall()
        #expect(model.isConfirmingInstall)
        #expect(recorder.calls.isEmpty)

        await model.acceptInstall()?.value

        #expect(recorder.calls == ["install"])
        #expect(model.content == .loaded(Self.enabledByPurrdr))
        #expect(model.notice == .restartCodex)
        #expect(model.canRestore)
    }

    @Test("同意不被記住:還原後再開啟又要問")
    func consentIsNotRemembered() async {
        let (model, _) = Self.make()
        await model.refresh()
        model.requestInstall()
        await model.acceptInstall()?.value
        await model.restore()

        model.requestInstall()

        #expect(model.isConfirmingInstall)
    }

    @Test("按下同意後對話框立刻收起(取消回呼晚於按鈕動作):照樣送出")
    func acceptSurvivesDialogDismissal() async {
        let (model, recorder) = Self.make()
        await model.refresh()
        model.requestInstall()

        let task = model.acceptInstall()
        model.cancelConfirmation()  // 系統在按鈕動作之後把 isPresented 設回 false
        await task?.value

        #expect(recorder.calls == ["install"])
        #expect(model.content == .loaded(Self.enabledByPurrdr))
    }

    @Test("取消同意:什麼都不送")
    func cancelSendsNothing() async {
        let (model, recorder) = Self.make()
        await model.refresh()
        model.requestInstall()

        model.cancelConfirmation()
        await model.acceptInstall()?.value

        #expect(recorder.calls.isEmpty)
        #expect(model.content == .loaded(CodexPaneTitleSetting(state: .notEnabled, installedByPurrdr: false)))
    }

    @Test("已開啟:不能再開,按了也不會送(不重複修改)")
    func alreadyEnabledDoesNotInstallAgain() async {
        let (model, recorder) = Self.make(setting: Self.enabledByPurrdr)
        await model.refresh()

        #expect(!model.canInstall)
        model.requestInstall()
        await model.acceptInstall()?.value

        #expect(!model.isConfirmingInstall)
        #expect(recorder.calls.isEmpty)
    }

    @Test("還原:不用再問,直接送 restore,沒有重開提示")
    func restoreNeedsNoConsent() async {
        let (model, recorder) = Self.make(setting: Self.enabledByPurrdr)
        await model.refresh()

        #expect(model.canRestore)
        await model.restore()

        #expect(recorder.calls == ["restore"])
        #expect(model.content == .loaded(CodexPaneTitleSetting(state: .notEnabled, installedByPurrdr: false)))
        #expect(model.notice == .restored)
    }

    @Test("原本就是使用者自己設的:不能還原、不送;沒有 Purrdr 的紀錄也是")
    func userConfiguredCannotRestore() async {
        let (model, recorder) = Self.make(setting: Self.enabledByUser)
        await model.refresh()

        #expect(!model.canRestore)
        await model.restore()

        #expect(recorder.calls.isEmpty)
    }

    @Test("還原時主機說沒動(原本就有、已被自己移除):照實說明,不說成已還原")
    func restoreSkippedIsExplained() async {
        let (model, recorder) = Self.make(setting: Self.enabledByPurrdr)
        recorder.setRestoreSkipped(.alreadyRemoved)
        await model.refresh()

        await model.restore()

        #expect(model.notice == .restoreSkipped(.alreadyRemoved))
    }

    @Test("唯讀裝置:讀得到,不能開也不能還原、不送")
    func readOnly() async {
        let (model, recorder) = Self.make(readOnly: true, setting: Self.enabledByPurrdr)
        await model.refresh()
        let (off, offRecorder) = Self.make(readOnly: true)
        await off.refresh()

        off.requestInstall()
        await off.acceptInstall()?.value
        await model.restore()

        #expect(model.isReadOnly && off.isReadOnly)
        #expect(!off.canInstall && !model.canRestore)
        #expect(recorder.calls.isEmpty && offRecorder.calls.isEmpty)
    }

    @Test("找不到 Codex、設定檔讀不了、不認得的狀態:都不能開")
    func unavailableStatesCannotInstall() async {
        for state in [CodexPaneTitleSetting.State.codexNotFound, .configUnreadable, .unknown] {
            let (model, recorder) = Self.make(setting: CodexPaneTitleSetting(state: state, installedByPurrdr: false))
            await model.refresh()

            #expect(!model.canInstall, "\(state)")
            model.requestInstall()
            await model.acceptInstall()?.value
            #expect(recorder.calls.isEmpty, "\(state)")
        }
    }

    @Test("主機服務沒宣告這項功能:內容是需要更新(帶已安裝版本),不能開啟、不送任何寫入")
    func oldHostService() async {
        let (model, recorder) = Self.make(tooOld: true)
        await model.refresh()

        #expect(model.content == .needsNewerHostService(installedVersion: "0.22.0"))
        #expect(!model.canInstall)
        #expect(recorder.calls.isEmpty)
    }

    @Test("開啟失敗:保留原狀態、說明原因、不提示重開", arguments: [
        CodexPaneTitleError.configNotFound, .configUnsafe, .permissionDenied, .failed("x"), .hostWriteFailed("x"),
    ])
    func installFailureExplains(error: CodexPaneTitleError) async {
        let (model, _) = Self.make(installError: error)
        await model.refresh()
        model.requestInstall()

        await model.acceptInstall()?.value

        #expect(model.content == .loaded(CodexPaneTitleSetting(state: .notEnabled, installedByPurrdr: false)))
        #expect(model.notice == nil)
        let text = model.actionError?.text ?? ""
        #expect(!text.isEmpty)
        #expect(text != HostErrorText.message(for: error), "要有白話下一步,不是原始錯誤:\(error)")
    }

    @Test("失敗後可以再試一次:再問一次同意,成功後清掉錯誤")
    func retryAfterFailure() async {
        let (model, recorder) = Self.make()
        recorder.setInstallError(.failed("x"))
        await model.refresh()
        model.requestInstall()
        await model.acceptInstall()?.value
        #expect(model.actionError != nil)

        recorder.setInstallError(nil)
        model.requestInstall()
        #expect(model.isConfirmingInstall)
        await model.acceptInstall()?.value

        #expect(recorder.calls == ["install", "install"])
        #expect(model.actionError == nil)
        #expect(model.content == .loaded(Self.enabledByPurrdr))
    }

    @Test("讀狀態卡住:期限到轉成失敗(可重試)")
    func hangTimesOut() async {
        let sleeper = RecordingSleeper(fires: { _ in true })
        let (model, _) = Self.make(statusHangs: true, sleep: sleeper.sleep)

        await model.refresh()

        guard case .failed = model.content else { Issue.record("應轉成失敗:\(model.content)"); return }
        #expect(model.loadFailed)
    }

    @Test("讀不到是不是唯讀裝置:與 Claude Code hook 一致,先當可寫(真的送出才由主機拒絕)")
    func readOnlyProbeFailureIsTreatedAsWritable() async {
        let (model, recorder) = Self.make(readOnlyFails: true)

        await model.refresh()

        #expect(model.content == .loaded(CodexPaneTitleSetting(state: .notEnabled, installedByPurrdr: false)))
        #expect(!model.isReadOnly)
        #expect(model.canInstall)
        model.requestInstall()
        await model.acceptInstall()?.value
        #expect(recorder.calls == ["install"])
    }

    @Test("送出時主機回唯讀裝置:切成唯讀,不再給開啟與還原,不顯示成一般失敗")
    func hostRejectsAsReadOnly() async {
        let (model, recorder) = Self.make(installError: nil)
        await model.refresh()
        recorder.setInstallThrowsReadOnly(true)
        model.requestInstall()

        await model.acceptInstall()?.value

        #expect(model.isReadOnly)
        #expect(!model.canInstall && !model.canRestore)
        #expect(model.actionError == nil)
    }

    @Test("host_write_failed 與 codex_pane_title_failed 各有自己的說明與下一步,主機回的原因放在詳細資訊")
    func writeFailureAndGenericFailureAreDistinct() async {
        let (written, _) = Self.make(installError: .hostWriteFailed("disk full at ~/.codex"))
        await written.refresh()
        written.requestInstall()
        await written.acceptInstall()?.value
        let (generic, _) = Self.make(installError: .failed("boom at step 3"))
        await generic.refresh()
        generic.requestInstall()
        await generic.acceptInstall()?.value

        #expect(written.actionError?.text != generic.actionError?.text)
        #expect(written.actionError?.text.contains("permissions") == true || written.actionError?.text.contains("write") == true)
        #expect(written.actionDetail == "disk full at ~/.codex")
        #expect(generic.actionDetail == "boom at step 3")
        #expect(generic.actionError?.text.contains("boom") == false, "原因只放在詳細資訊,不混進主說明")
    }

    @Test("沒有主機原因的錯誤:沒有詳細資訊;下一次動作清掉舊的詳細資訊")
    func detailOnlyWhenHostGaveOne() async {
        let (model, recorder) = Self.make(installError: .failed("x"))
        await model.refresh()
        model.requestInstall()
        await model.acceptInstall()?.value
        #expect(model.actionDetail == "x")

        recorder.setInstallError(nil)
        model.requestInstall()
        await model.acceptInstall()?.value
        #expect(model.actionDetail == nil)

        let (unsafe, _) = Self.make(installError: .configUnsafe)
        await unsafe.refresh()
        unsafe.requestInstall()
        await unsafe.acceptInstall()?.value
        #expect(unsafe.actionDetail == nil)
    }
}
