import Foundation
import PurrdrAgentFeatures
import PurrdrCore
import PurrdrTestSupport
import Synchronization
import Testing

/// #1020 特性測試:Claude hook 設定項的「動作狀態機」行為(Antigravity 手機核准、Codex 標題已於 #1486 刪除,改由主機的啟用登記處理)。
/// 抽共用實作前後都要通過(行為不變的重構);各項自己的規則仍在各自的測試檔。
@MainActor
@Suite("主機設定項:共用動作狀態機特性")
struct HostSettingItemCharacterizationTests {
    enum Kind: String, CaseIterable, Sendable {
        case claudeHook
    }

    /// 連線替身的腳本:前幾次安裝要失敗、丟什麼、要不要卡住。
    private final class Script: Sendable {
        private let state = Mutex<(installs: Int, failFirst: Int, error: HostServiceError?, hangs: Bool)>((0, 0, nil, false))
        var installs: Int { state.withLock { $0.installs } }

        func configure(failFirst: Int, error: HostServiceError, hangs: Bool) {
            state.withLock {
                $0.failFirst = failFirst
                $0.error = error
                $0.hangs = hangs
            }
        }

        /// 記一次安裝;回該丟的錯誤(沒有就 `nil`)與是否卡住。
        func nextInstall() -> (error: HostServiceError?, hangs: Bool) {
            state.withLock { (value: inout (installs: Int, failFirst: Int, error: HostServiceError?, hangs: Bool)) -> (error: HostServiceError?, hangs: Bool) in
                value.installs += 1
                return (value.installs <= value.failFirst ? value.error : nil, value.hangs)
            }
        }
    }

    private static func hang() async {
        await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
    }

    private struct ClaudeConnection: ForwardingHostConnection, ClaudeHooksManaging {
        let base: any HostConnection = FailingHostConnection(error: FakeHostConnectionError.unsupported)
        let script: Script
        func isReadOnlyDevice() async throws -> Bool { false }
        func claudeHooksState() async throws -> ClaudeHooksState { ClaudeHooksState(isActive: false, claudeFound: true) }
        func installClaudeHooks() async throws -> ClaudeHooksState {
            let next = script.nextInstall()
            if next.hangs { await HostSettingItemCharacterizationTests.hang() }
            if let error = next.error { throw error }
            return ClaudeHooksState(isActive: true, claudeFound: true)
        }
        func removeClaudeHooks() async throws -> ClaudeHooksState { ClaudeHooksState(isActive: false, claudeFound: true) }
    }

    /// model 的共同介面。
    private struct Probe {
        var refresh: @MainActor () async -> Void
        var requestInstall: @MainActor () -> Void
        var accept: @MainActor () -> Task<Void, Never>?
        var cancel: @MainActor () -> Void
        var isConfirmingInstall: @MainActor () -> Bool
        var isWorking: @MainActor () -> Bool
        var actionError: @MainActor () -> DisplayedError?
        var isReadOnly: @MainActor () -> Bool
        var canInstall: @MainActor () -> Bool
        var needsLoad: @MainActor () -> Bool
        var script: Script
    }

    private static func probe(
        _ kind: Kind, failFirst: Int = 0, error: HostServiceError = HostServiceError.unexpectedResponse, hangs: Bool = false,
        sleep: @escaping Sleep = Sleeping.task
    ) -> Probe {
        let script = Script()
        script.configure(failFirst: failFirst, error: error, hangs: hangs)
        switch kind {
        case .claudeHook:
            let model = ClaudeHooksSettingsModel(connection: ClaudeConnection(script: script), sleep: sleep)
            return Probe(
                refresh: { await model.refresh() }, requestInstall: { model.requestInstall() }, accept: { model.acceptInstall() },
                cancel: { model.cancelConfirmation() }, isConfirmingInstall: { model.isConfirmingInstall }, isWorking: { model.isWorking },
                actionError: { model.actionError }, isReadOnly: { model.isReadOnly }, canInstall: { model.canInstall },
                needsLoad: { model.needsLoad }, script: script)
        }
    }

    @Test("還沒讀過:needsLoad 為真、不能開啟;讀完才可以", arguments: Kind.allCases)
    func needsLoadUntilRefreshed(kind: Kind) async {
        let probe = Self.probe(kind)

        #expect(probe.needsLoad())
        #expect(!probe.canInstall())
        probe.requestInstall()
        #expect(!probe.isConfirmingInstall())

        await probe.refresh()

        #expect(!probe.needsLoad())
        #expect(probe.canInstall())
    }

    @Test("沒有待確認的動作就按同意:什麼都不送、回傳 nil", arguments: Kind.allCases)
    func acceptWithoutConfirmationSendsNothing(kind: Kind) async {
        let probe = Self.probe(kind)
        await probe.refresh()

        let task = probe.accept()

        #expect(task == nil)
        #expect(probe.script.installs == 0)
    }

    @Test("同意:確認同步收起(任務還沒跑),之後的取消回呼不影響已送出的動作", arguments: Kind.allCases)
    func acceptClearsConfirmationSynchronously(kind: Kind) async {
        let probe = Self.probe(kind)
        await probe.refresh()
        probe.requestInstall()
        #expect(probe.isConfirmingInstall())

        let task = probe.accept()

        #expect(!probe.isConfirmingInstall())
        probe.cancel()
        await task?.value
        #expect(probe.script.installs == 1)
        #expect(!probe.isWorking())
        #expect(probe.actionError() == nil)
    }

    @Test("取消確認:什麼都不送、不進入處理中", arguments: Kind.allCases)
    func cancelSendsNothing(kind: Kind) async {
        let probe = Self.probe(kind)
        await probe.refresh()
        probe.requestInstall()

        probe.cancel()

        #expect(!probe.isConfirmingInstall())
        #expect(!probe.isWorking())
        #expect(probe.script.installs == 0)
    }

    @Test("動作失敗:說明原因、處理中結束;再試一次成功後清掉錯誤", arguments: Kind.allCases)
    func failureThenRetryClearsError(kind: Kind) async {
        let probe = Self.probe(kind, failFirst: 1)
        await probe.refresh()

        probe.requestInstall()
        await probe.accept()?.value
        #expect(probe.actionError() != nil)
        #expect(!probe.isWorking())

        probe.requestInstall()
        await probe.accept()?.value
        #expect(probe.actionError() == nil)
        #expect(probe.script.installs == 2)
    }

    @Test("動作卡住:期限到轉成可重試的失敗,處理中結束", arguments: Kind.allCases)
    func hangingActionTimesOut(kind: Kind) async {
        let sleeper = RecordingSleeper(fires: { _ in true })
        let probe = Self.probe(kind, hangs: true, sleep: sleeper.sleep)
        await probe.refresh()

        probe.requestInstall()
        await probe.accept()?.value

        #expect(probe.actionError() != nil)
        #expect(!probe.isWorking())
    }

    @Test("動作途中主機回唯讀裝置:當一般失敗顯示", arguments: Kind.allCases)
    func readOnlyRejectionDuringAction(kind: Kind) async {
        let probe = Self.probe(kind, failFirst: 1, error: HostServiceError.readOnlyDevice)
        await probe.refresh()

        probe.requestInstall()
        await probe.accept()?.value

        #expect(probe.actionError() != nil)
        #expect(!probe.isReadOnly())
    }
}
